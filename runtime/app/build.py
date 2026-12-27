#!/usr/bin/env python3
"""Build the App (ADR 0003) for macOS or iPad. Never installs or launches.

The Xcode project is generated under ignored build/ and links the Swift package in ios/HarnessApp.
The bundle carries the prepared web root (`make web`) and the
verified Linux guest inputs. No user disk input. The iPad bundle also embeds the verified in-process
QEMU framework closure; it is signed only with a private `--signing-file` (team, signing style, profile and, for a
different developer account, the bundle ID).
Usage: python3 runtime/app/build.py [--sdk macosx|iphoneos] [--web DIR]
       [--inputs DIR] [--executor DIR] [--signing-file JSON | --unsigned-ipa] [--notices DIR] [--output DIR]
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import zlib
import zipfile

SOURCE = Path(__file__).resolve().parent
REPO = SOURCE.parents[1]
PACKAGE = REPO / 'ios/HarnessApp'
APP_SOURCES = PACKAGE / 'App/Sources'
LEASE = REPO / 'runtime/guest-agent'
EXECUTOR = REPO / 'build/executor'
QEMU = 'qemu-aarch64-softmmu.framework'
SIGNING = {'DEVELOPMENT_TEAM', 'CODE_SIGN_STYLE', 'PROVISIONING_PROFILE_SPECIFIER', 'PRODUCT_BUNDLE_IDENTIFIER'}
FILES = ('Image', 'initramfs.gz', 'system.raw')
GIT_SCRIPTS = ('native-git-objects.js', 'native-git-match.js', 'native-git-xdiff.js', 'native-git.js')
WEB_ADAPTATIONS = json.loads((SOURCE / 'web-adaptations.json').read_text())
BUNDLE_ID = 'org.lvivvde.harness.candidate'
NAME = 'DeepSeekHarness'  # not the package module's name
VERSION = '1.1.0'
BUILD_NUMBER = '5'
PRODUCTS = ('HarnessCore', 'ModelGateway')


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def check_output(output, inputs=()):
    # Generated projects and logs hold private machine paths. Keep them under ignored build/.
    absolute = output.resolve()
    if (REPO / 'build') not in absolute.parents:
        raise ValueError('OUTPUT_MUST_BE_IN_IGNORED_BUILD')
    for item in inputs:
        if item and (item.resolve().is_relative_to(absolute) or absolute.is_relative_to(item.resolve())):
            raise ValueError('OUTPUT_OVERLAPS_INPUT')
    if absolute.exists() and any(absolute.iterdir()) and not (
            absolute / 'project' / (NAME + '.xcodeproj') / 'project.pbxproj').is_file():
        raise ValueError('OUTPUT_DIRECTORY_NOT_GENERATED')


def validate_inputs(inputs):
    """The guest the macOS slice boots: exactly the prepared kernel, initramfs and system disk."""
    manifest = json.loads((inputs / 'inputs.json').read_text())
    if set(manifest['files']) != set(FILES):
        raise ValueError('INPUT_SET_REFUSED')
    for name in FILES:
        if digest(inputs / name) != manifest['files'][name]:
            raise ValueError('INPUT_HASH_MISMATCH')
    # The initramfs embeds the guest agent; it must be the committed one the gateway speaks to.
    for name in ('init.sh', 'agent.cjs'):
        if digest(LEASE / name) != manifest['leaseSourceSha256'][name]:
            raise ValueError('GUEST_SOURCE_CHANGED')
    if (inputs / 'token-private').exists():
        raise ValueError('STATIC_TOKEN_REFUSED')
    validate_initramfs(inputs / 'initramfs.gz')
    return manifest


def validate_initramfs(path):
    """Check the payload itself. Shipping a second member or a prepared token is forbidden."""
    required = {b'init': (LEASE / 'init.sh').read_bytes(), b'probe-agent.cjs': (LEASE / 'agent.cjs').read_bytes()}
    refused = 'INITRAMFS_REFUSED'
    decoder = zlib.decompressobj(16 + zlib.MAX_WBITS)
    try:
        archive = decoder.decompress(path.read_bytes(), 64 << 20)
    except zlib.error as error:
        raise ValueError(refused) from error
    if not decoder.eof or decoder.unused_data:
        raise ValueError(refused)
    cursor = 0
    while True:
        head = archive[cursor:cursor + 110]
        if not re.fullmatch(rb'070701[a-fA-F0-9]{104}', head):
            raise ValueError(refused)
        size, length = int(head[54:62], 16), int(head[94:102], 16)
        cursor += 110
        name = archive[cursor:cursor + length]
        if not name.endswith(b'\0') or b'\0' in name[:-1]:
            raise ValueError(refused)
        name = name[:-1]
        if name == b'probe-token':
            raise ValueError('STATIC_TOKEN_REFUSED')
        if any(part in (b'', b'.', b'..') for part in name.split(b'/')):
            raise ValueError(refused)
        start = (cursor + length + 3) & ~3
        cursor = (start + size + 3) & ~3
        if cursor > len(archive):
            raise ValueError(refused)
        if name == b'TRAILER!!!':
            if size or archive[cursor:].strip(b'\0'):
                raise ValueError(refused)
            break
        if name in (b'init', b'probe-agent.cjs'):
            if (int(head[14:22], 16) & 0o170000) != 0o100000 or archive[start:start + size] != required.pop(name, None):
                raise ValueError('GUEST_SOURCE_CHANGED')
    if required:
        raise ValueError('GUEST_SOURCE_CHANGED')
    return archive


def bundled_inputs(manifest, cpio):
    files = dict(manifest['files'])
    del files['initramfs.gz']
    files['initramfs.cpio'] = hashlib.sha256(cpio).hexdigest()
    return files


def validate_web(web):
    """The prepared web root, file for file as `prepare.mjs` recorded it."""
    receipt = json.loads((web / 'web-receipt.json').read_text())
    if receipt.get('adaptations') != WEB_ADAPTATIONS:
        raise ValueError('WEB_ADAPTATIONS_REFUSED')
    required = {'index.html', 'worker.js', 'connector.js', *GIT_SCRIPTS}
    if not required <= set(receipt['files']):
        raise ValueError('WEB_SET_REFUSED')
    actual = {str(p.relative_to(web)) for p in web.rglob('*') if p.is_file()} - {'web-receipt.json'}
    if actual != set(receipt['files']):
        raise ValueError('WEB_SET_REFUSED')
    for name, expected in receipt['files'].items():
        if digest(web / name) != expected:
            raise ValueError('WEB_HASH_MISMATCH')
    return receipt


def validate_notices(directory):
    index = directory / 'index.json'
    entries = json.loads(index.read_text())
    expected = {'index.json'}
    if not entries or not isinstance(entries, list):
        raise ValueError('NOTICES_REFUSED')
    for item in entries:
        if not isinstance(item, dict) or set(item) != {'group', 'title', 'file', 'sha256'}:
            raise ValueError('NOTICES_REFUSED')
        path = item['file']
        if (not re.fullmatch(r'[0-9]{3,5}\.txt', path) or path in expected
                or not item['group'] or not item['title'] or digest(directory / path) != item['sha256']):
            raise ValueError('NOTICES_REFUSED')
        expected.add(path)
    if {p.name for p in directory.iterdir() if p.is_file()} != expected or any(
            p.is_symlink() or not p.is_file() for p in directory.iterdir()):
        raise ValueError('NOTICES_REFUSED')
    return digest(index)


def validate_executor(executor):
    """The in-process QEMU closure, framework for framework as `frameworks.json` recorded it."""
    frameworks = json.loads((executor / 'frameworks.json').read_text())['frameworks']
    expected = {item['framework'] for item in frameworks}
    actual = {path.name for path in (executor / 'Frameworks').iterdir()}
    if actual != expected or QEMU not in expected:
        raise ValueError('EXECUTOR_CLOSURE_REFUSED')
    for item in frameworks:
        name = item['framework']
        if not re.fullmatch(r'[A-Za-z0-9_.-]+\.framework', name):
            raise ValueError('EXECUTOR_CLOSURE_REFUSED')
        if digest(executor / 'Frameworks' / name / name.removesuffix('.framework')) != item['sha256']:
            raise ValueError('EXECUTOR_HASH_MISMATCH')
    return {item['framework']: item['sha256'] for item in frameworks}


def signing_settings(path):
    """Private signing settings as xcodebuild arguments: the team, and optionally style, profile and bundle ID."""
    settings = json.loads(path.read_text())
    if (not isinstance(settings, dict) or not settings.get('DEVELOPMENT_TEAM') or set(settings) - SIGNING
            or not all(isinstance(value, str) and value for value in settings.values())):
        raise ValueError('SIGNING_SETTINGS_REFUSED')
    if not re.fullmatch(r'[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+', settings.get('PRODUCT_BUNDLE_IDENTIFIER', BUNDLE_ID)):
        raise ValueError('SIGNING_SETTINGS_REFUSED')
    return [key + '=' + value for key, value in sorted(settings.items())]


EMBED = '''set -euo pipefail
dest="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
rm -rf "$dest/Web" "$dest/LinuxInputs" "$dest/Notices"
mkdir -p "$dest/LinuxInputs"
if [[ -n "${APP_NOTICES:-}" ]]; then
  cp -R "$APP_NOTICES" "$dest/Notices"
fi
cp -R "$APP_WEB" "$dest/Web"
cp "$APP_CPIO" "$dest/LinuxInputs/initramfs.cpio"
for name in Image system.raw; do
  cp -c "$APP_INPUTS/$name" "$dest/LinuxInputs/$name" 2>/dev/null || cp "$APP_INPUTS/$name" "$dest/LinuxInputs/$name"
done
'''

# iPad only: the QEMU closure, stripped and never carrying an earlier signature, re-signed with this
# build's identity when signing is allowed; `qemu` is QEMU's (empty) data directory.
EMBED_EXECUTOR = '''
: "${APP_EXECUTOR:?verified executor required}"
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
rm -rf "$dest/qemu"
mkdir -p "$dest/qemu" "$frameworks"
for source in "$APP_EXECUTOR"/Frameworks/*.framework; do
  target="$frameworks/$(basename "$source")"
  rm -rf "$target"
  ditto "$source" "$target"
  codesign --remove-signature "$target" 2>/dev/null || true
  xcrun strip -x -S "$target/$(basename "$source" .framework)"
  if [[ "${CODE_SIGNING_ALLOWED:-NO}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$target"
  fi
done
'''


def project(output, sdk, *, signing_only=False):
    """Small generated project: the App sources over the package's products."""
    mac = sdk == 'macosx'
    stage = output / 'project'
    sources = stage / 'Sources'
    sources.mkdir(parents=True)
    if signing_only:
        (sources / 'main.swift').write_text('print("Development signing template")\n')
    else:
        for path in sorted(APP_SOURCES.glob('*.swift')):
            shutil.copyfile(path, sources / path.name)
    info = {
        'CFBundleDisplayName': 'DeepSeek Harness', 'CFBundleExecutable': '$(EXECUTABLE_NAME)',
        'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)', 'CFBundleName': NAME,
        'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': VERSION, 'CFBundleVersion': BUILD_NUMBER,
        'NSAppTransportSecurity': {'NSAllowsLocalNetworking': True},
    }
    info.update({'LSMinimumSystemVersion': '$(MACOSX_DEPLOYMENT_TARGET)', 'NSPrincipalClass': 'NSApplication'} if mac else {
        'LSRequiresIPhoneOS': True, 'UILaunchScreen': {},
        'UTExportedTypeDeclarations': [{
            'UTTypeIdentifier': 'org.lvivvde.harness.project-backup',
            'UTTypeDescription': 'DeepSeek Harness Workspace Backup',
            'UTTypeConformsTo': ['public.data'],
            'UTTypeTagSpecification': {'public.filename-extension': ['dshbackup']},
        }],
        'UIApplicationSceneManifest': {'UIApplicationSupportsMultipleScenes': False},
        'UISupportedInterfaceOrientations~ipad': ['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown',
                                                  'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'],
    })
    (stage / 'Info.plist').write_bytes(plistlib.dumps(info))
    objects = {}

    def object(key, isa, **values):
        identifier = hashlib.sha256(key.encode()).hexdigest()[:24].upper()
        objects[identifier] = {'isa': isa, **values}
        return identifier

    references, builds = [], []
    for path in sorted(sources.iterdir()):
        reference = object(path.name, 'PBXFileReference', path='Sources/' + path.name, sourceTree='<group>',
                           lastKnownFileType='sourcecode.swift')
        references.append(reference)
        builds.append(object(path.name + '-build', 'PBXBuildFile', fileRef=reference))
    app = object('app', 'PBXFileReference', path=NAME + '.app', sourceTree='BUILT_PRODUCTS_DIR', explicitFileType='wrapper.application')
    products = object('products', 'PBXGroup', name='Products', children=[app], sourceTree='<group>')
    group = object('group', 'PBXGroup', children=references + [products], sourceTree='<group>')
    sources_phase = object('sources', 'PBXSourcesBuildPhase', files=builds, buildActionMask=2147483647, runOnlyForDeploymentPostprocessing=0)
    phases = [sources_phase]
    if not mac and not signing_only:
        catalog = stage / 'Assets.xcassets'
        icons = catalog / 'AppIcon.appiconset'
        icons.mkdir(parents=True)
        info = {'version': 1, 'author': 'xcode'}
        (catalog / 'Contents.json').write_text(json.dumps({'info': info}))
        image = {'filename': 'AppIcon.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}
        (icons / 'Contents.json').write_text(json.dumps({'info': info, 'images': [image]}))
        ref = object('assets', 'PBXFileReference', path=catalog.name, sourceTree='<group>', lastKnownFileType='folder.assetcatalog')
        objects[group]['children'].append(ref)
        resources = object('icon-build', 'PBXBuildFile', fileRef=ref)
        phases.append(object('resources', 'PBXResourcesBuildPhase', files=[resources], buildActionMask=2147483647,
                             runOnlyForDeploymentPostprocessing=0))
    packages, dependencies = [], []
    if not signing_only:
        package = object('package', 'XCLocalSwiftPackageReference', relativePath=os.path.relpath(PACKAGE, stage))
        linked = []
        packages.append(package)
        for product in PRODUCTS:
            dependency = object(product, 'XCSwiftPackageProductDependency', package=package, productName=product)
            dependencies.append(dependency)
            linked.append(object(product + '-build', 'PBXBuildFile', productRef=dependency))
        frameworks_phase = object('frameworks', 'PBXFrameworksBuildPhase', files=linked, buildActionMask=2147483647, runOnlyForDeploymentPostprocessing=0)
        embed = object('embed', 'PBXShellScriptBuildPhase', name='Embed web root and guest inputs', files=[], inputPaths=[], outputPaths=[],
                       alwaysOutOfDate=1, buildActionMask=2147483647, runOnlyForDeploymentPostprocessing=0,
                       shellPath='/bin/bash', shellScript=EMBED if mac else EMBED + EMBED_EXECUTOR)
        phases.extend([frameworks_phase, embed])
    settings = {
        'PRODUCT_BUNDLE_IDENTIFIER': BUNDLE_ID, 'PRODUCT_NAME': NAME, 'SWIFT_VERSION': '5.0',
        'INFOPLIST_FILE': 'Info.plist', 'SDKROOT': sdk, 'ARCHS': 'arm64',
        'ENABLE_USER_SCRIPT_SANDBOXING': 'NO', 'SWIFT_OPTIMIZATION_LEVEL': '-O',
        'ALWAYS_SEARCH_USER_PATHS': 'NO', 'DEBUG_INFORMATION_FORMAT': 'dwarf-with-dsym',
        'DEPLOYMENT_POSTPROCESSING': 'YES', 'STRIP_INSTALLED_PRODUCT': 'YES', 'STRIP_STYLE': 'non-global',
    }
    settings.update({'MACOSX_DEPLOYMENT_TARGET': '13.0', 'COMBINE_HIDPI_IMAGES': 'YES',
                     'LD_RUNPATH_SEARCH_PATHS': ['$(inherited)', '@executable_path/../Frameworks']} if mac else {
        'IPHONEOS_DEPLOYMENT_TARGET': '16.0', 'TARGETED_DEVICE_FAMILY': '2', 'CODE_SIGN_STYLE': 'Automatic',
        'SUPPORTED_PLATFORMS': 'iphoneos', 'ASSETCATALOG_COMPILER_APPICON_NAME': 'AppIcon',
        'LD_RUNPATH_SEARCH_PATHS': ['$(inherited)', '@executable_path/Frameworks']})
    if signing_only:
        settings.pop('ASSETCATALOG_COMPILER_APPICON_NAME', None)
    configuration = object('release', 'XCBuildConfiguration', name='Release', buildSettings=settings)
    config_list = object('config-list', 'XCConfigurationList', buildConfigurations=[configuration], defaultConfigurationName='Release', defaultConfigurationIsVisible=0)
    target = object('target', 'PBXNativeTarget', name=NAME, productName=NAME, productReference=app,
                    productType='com.apple.product-type.application', buildConfigurationList=config_list,
                    buildPhases=phases, buildRules=[], dependencies=[],
                    packageProductDependencies=dependencies)
    root = object('root', 'PBXProject', attributes={}, buildConfigurationList=config_list, compatibilityVersion='Xcode 14.0',
                  developmentRegion='en', knownRegions=['en', 'Base'], mainGroup=group, productRefGroup=products,
                  projectDirPath='', projectRoot='', targets=[target], packageReferences=packages)
    xcode = stage / (NAME + '.xcodeproj')
    xcode.mkdir()
    (xcode / 'project.pbxproj').write_bytes(plistlib.dumps({'archiveVersion': '1', 'classes': {}, 'objectVersion': '60', 'objects': objects, 'rootObject': root}))
    return xcode


def package_unsigned(app, output):
    """Create a plain Payload ZIP. Do not copy resource forks, Finder metadata or local ownership."""
    paths = sorted(app.rglob('*'))
    forbidden = {'_codesignature', 'coderesources', 'embedded.provisionprofile', 'token-private',
                 'probe-token', 'user.raw', 'signing.json', 'signing-private.json'}
    for path in paths:
        if (path.is_symlink() or not (path.is_dir() or path.is_file()) or path.name.startswith('.')
                or path.name.lower() in forbidden or '\\' in path.name
                or path.suffix.lower() in {'.mobileprovision', '.p12', '.key', '.pem', '.cer', '.log'}):
            raise ValueError('PUBLIC_PAYLOAD_REFUSED')
    partial = output.with_suffix('.ipa.partial')
    with zipfile.ZipFile(partial, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path in paths:
            name = 'Payload/' + app.name + '/' + path.relative_to(app).as_posix()
            info = zipfile.ZipInfo(name + ('/' if path.is_dir() else ''))
            info.create_system = 3
            if path.is_dir():
                info.external_attr = (0o040755 << 16) | 0x10
                archive.writestr(info, b'')
            else:
                info.external_attr = (0o100755 if path.stat().st_mode & 0o111 else 0o100644) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                with path.open('rb') as source, archive.open(info, 'w') as dest:
                    shutil.copyfileobj(source, dest, length=1024 * 1024)
    partial.replace(output)


def remove_adhoc_signatures(app):
    """Xcode, ld and strip can each leave an ad-hoc signature even with signing disabled."""
    for binary in [app / NAME, *(p / p.stem for p in sorted((app / 'Frameworks').glob('*.framework')))]:
        def signed():
            return b'LC_CODE_SIGNATURE' in subprocess.check_output(['xcrun', 'otool', '-l', str(binary)])
        if signed():
            subprocess.run(['codesign', '--remove-signature', str(binary)], check=True, capture_output=True)
            if signed():
                raise ValueError('UNSIGNED_BINARY_REFUSED')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sdk', choices=['macosx', 'iphoneos'], default='macosx')
    parser.add_argument('--web', type=Path, default=REPO / 'build/app/Web')
    parser.add_argument('--inputs', type=Path, default=REPO / 'build/guest')
    parser.add_argument('--executor', type=Path, default=EXECUTOR, help='iPad: prepared QEMU framework closure')
    parser.add_argument('--notices', type=Path, help='directory of verified open-source notices')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--unsigned-ipa', action='store_true', help='iPad only: package without a profile or signature')
    mode.add_argument('--signing-file', type=Path, help='iPad: private JSON with the team (and style, profile, bundle ID)')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    mac, sdk = args.sdk == 'macosx', args.sdk
    default = 'app' if mac else 'ipad'
    web, inputs = args.web.resolve(), args.inputs.resolve()
    output = (args.output or REPO / 'build/app' / default).resolve()
    check_output(output, [web, inputs, args.executor, args.notices, args.signing_file])
    manifest = validate_inputs(inputs)
    web_receipt = validate_web(web)
    device = sdk == 'iphoneos'
    if args.unsigned_ipa and not device:
        raise ValueError('UNSIGNED_IPA_ONLY_FOR_IPAD')
    if args.unsigned_ipa and not args.notices:
        raise ValueError('NOTICES_REQUIRED')
    notices = validate_notices(args.notices) if args.notices else None
    executor = validate_executor(args.executor.resolve()) if device else None
    signing = signing_settings(args.signing_file) if args.signing_file else None
    if signing is not None and not device:
        raise ValueError('SIGNING_ONLY_FOR_IPAD')
    bundle_id = next((s.split('=', 1)[1] for s in signing or [] if s.startswith('PRODUCT_BUNDLE_IDENTIFIER=')), BUNDLE_ID)
    if output.exists():
        shutil.rmtree(output)
    output.mkdir(parents=True)
    # The IPA is already a compressed archive. Avoid another gzip pass inside interpreted Linux.
    cpio = validate_initramfs(inputs / 'initramfs.gz')
    boot = output / 'initramfs.cpio'
    boot.write_bytes(cpio)
    resources = bundled_inputs(manifest, cpio)
    xcode = project(output, sdk)
    if device:
        subprocess.run(['xcrun', '--sdk', 'macosx', 'swift', str(SOURCE / 'icon.swift'),
                        str(xcode.parent / 'Assets.xcassets/AppIcon.appiconset/AppIcon.png')], check=True)
    command = ['xcodebuild', '-project', str(xcode), '-scheme', NAME, '-configuration', 'Release', '-sdk', sdk,
               '-derivedDataPath', str(output / 'derived'),
               'APP_WEB=' + str(web), 'APP_CPIO=' + str(boot), 'APP_INPUTS=' + str(inputs), 'build']
    if args.notices:
        command.insert(-1, 'APP_NOTICES=' + str(args.notices.resolve()))
    if device:
        command.insert(-1, 'APP_EXECUTOR=' + str(args.executor.resolve()))
    if signing is None:
        command.insert(-1, 'CODE_SIGNING_ALLOWED=NO')
    else:
        command[-1:-1] = ['-allowProvisioningUpdates', 'CODE_SIGNING_ALLOWED=YES', *signing]
    with (output / 'build-private.log').open('w') as log:
        code = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode
    app = output / ('derived/Build/Products/Release/' if mac else f'derived/Build/Products/Release-{sdk}/') / (NAME + '.app')
    bundled = app / 'Contents/Resources' if mac else app
    binary = (app / 'Contents/MacOS' if mac else app) / NAME
    completed = code == 0 and binary.is_file()
    if completed:
        if plistlib.loads((app / ('Contents/Info.plist' if mac else 'Info.plist')).read_bytes())['CFBundleIdentifier'] != bundle_id:
            raise ValueError('APP_IDENTITY_REFUSED')
        if {p.name for p in (bundled / 'LinuxInputs').iterdir()} != set(resources):
            raise ValueError('BUNDLED_INPUT_SET_MISMATCH')
        for name in resources:
            if digest(bundled / 'LinuxInputs' / name) != resources[name]:
                raise ValueError('BUNDLED_INPUT_HASH_MISMATCH')
        if validate_web(bundled / 'Web')['files'] != web_receipt['files']:
            raise ValueError('BUNDLED_WEB_MISMATCH')
        if notices and validate_notices(bundled / 'Notices') != notices:
            raise ValueError('BUNDLED_NOTICES_MISMATCH')
        if device and {p.name for p in (app / 'Frameworks').iterdir() if p.name != 'ModelGateway.framework'} != set(executor):
            raise ValueError('BUNDLED_EXECUTOR_SET_REFUSED')
        if signing is not None and subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)],
                                                  capture_output=True).returncode != 0:
            raise ValueError('SIGNATURE_REFUSED')
    signed = completed and signing is not None
    ipa = output / (NAME + '.ipa') if signed and device else None
    if completed and args.unsigned_ipa:
        remove_adhoc_signatures(app)
        ipa = output / f'{NAME}-{VERSION}-unsigned.ipa'
        package_unsigned(app, ipa)
    elif ipa:
        # Personal sideloading only. Never export this archive to a public release.
        payload = output / 'ipa' / 'Payload'
        shutil.rmtree(payload.parent, ignore_errors=True)
        payload.mkdir(parents=True)
        subprocess.run(['cp', '-cR', str(app), str(payload)], check=True)
        subprocess.run(['ditto', '-c', '-k', '--norsrc', str(payload.parent), str(ipa)], check=True)
        shutil.rmtree(payload.parent)
    receipt = {'completed': completed, 'bundleId': bundle_id, 'platform': sdk, 'signed': signed, 'installed': False,
               'inputs': resources, 'preparedInputs': manifest['files'], 'leaseSourceSha256': manifest['leaseSourceSha256'],
               'web': {'harnessVersion': web_receipt.get('harnessVersion'), 'runtimeVersion': web_receipt.get('runtimeVersion'),
                       'configSha256': web_receipt.get('configSha256'), 'files': len(web_receipt['files'])},
               'executor': executor, 'noticesSha256': notices,
               'appSourceSha256': {p.name: digest(p) for p in sorted(APP_SOURCES.glob('*.swift'))},
               'coreSha256': {p.name: digest(p) for p in sorted((PACKAGE / 'Sources/Core').glob('*.swift'))},
               'appBinarySha256': digest(binary) if completed else None,
               'version': VERSION, 'build': BUILD_NUMBER, 'ipaSha256': digest(ipa) if ipa else None}
    (output / 'build-safe.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps({'completed': completed, 'bundleId': bundle_id, 'platform': sdk, 'signed': signed, 'installed': False,
                      'app': str(app.relative_to(REPO)), 'ipa': str(ipa.relative_to(REPO)) if ipa else None, 'receipt': str((output / 'build-safe.json').relative_to(REPO))}))
    return 0 if completed else 1


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as error:
        # No credentials or machine paths in stdout; raw Xcode diagnostics stay in build/.
        reason = str(error) if isinstance(error, ValueError) and re.fullmatch(r'[A-Z_]+', str(error)) else type(error).__name__
        print('BUILD_FAILED:' + reason, file=sys.stderr)
        sys.exit(1)
