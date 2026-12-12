#!/usr/bin/env python3
"""Sign a verified DeepSeek Harness release locally with your own Xcode development team."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile

from audit import BASE, EXPECTED, build, install_name, macho, require, safe_name

PRODUCT = Path('derived/Build/Products/Release-iphoneos') / (build.NAME + '.app')


def extract(ipa, sha256, destination):
    """Check the downloaded bytes before opening the ZIP, contacting Xcode or requesting signing."""
    binaries = {build.NAME: set()}
    for name, linked in EXPECTED.items():
        binaries[f'Frameworks/{name}.framework/{name}'] = {install_name(lib) for lib in linked}
    with ipa.open('rb') as stream:
        require(hashlib.file_digest(stream, 'sha256').hexdigest() == sha256, 'IPA_HASH_MISMATCH')
        stream.seek(0)
        with zipfile.ZipFile(stream) as archive:
            names = set()
            require(len(archive.filelist) < 10000 and sum(f.file_size for f in archive.filelist) < 1 << 30,
                    'IPA_SIZE_REFUSED')
            for entry in archive.infolist():
                safe_name(entry.filename)
                relative = entry.filename.removeprefix(BASE)
                mode = entry.external_attr >> 16
                key = relative.rstrip('/').casefold()
                require(entry.filename.startswith(BASE) and key not in names and
                        (stat.S_ISDIR(mode) if entry.is_dir() else stat.S_ISREG(mode)), 'IPA_PATH_REFUSED')
                names.add(key)
                if not entry.is_dir():
                    require(bool(mode & 0o111) == (relative in binaries), 'IPA_EXECUTABLE_REFUSED')
                path = Path(archive.extract(entry, destination))
                path.chmod(0o755 if entry.is_dir() or relative in binaries else 0o644)
    app = destination / BASE
    for name, linked in binaries.items():
        require(macho((app / name).read_bytes()) == linked, 'UNEXPECTED_PROGRAM')
    frameworks = {p.name for p in (app / 'Frameworks').iterdir()}
    require(frameworks == {n + '.framework' for n in EXPECTED}, 'FRAMEWORK_SET_REFUSED')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    require(info['CFBundleIdentifier'] == build.BUNDLE_ID and info['CFBundleExecutable'] == build.NAME
            and info['CFBundleShortVersionString'] == build.VERSION and info['CFBundleVersion'] == build.BUILD_NUMBER
            and info['UIDeviceFamily'] == [2], 'APP_IDENTITY_REFUSED')
    build.validate_web(app / 'Web')
    build.validate_notices(app / 'Notices')
    return app, info


def validate_identity(profile, attrs, cert, bundle):
    allowed = {'application-identifier', 'com.apple.developer.team-identifier', 'get-task-allow'}
    expiration = profile['ExpirationDate']
    if expiration.tzinfo is None:
        expiration = expiration.replace(tzinfo=timezone.utc)
    require(expiration > datetime.now(timezone.utc) and profile['ProvisionedDevices'], 'PROFILE_NOT_CURRENT')
    require(cert in profile['DeveloperCertificates'] and set(attrs) == allowed and attrs['get-task-allow'] is True,
            'DEVELOPMENT_IDENTITY_REFUSED')
    team = attrs['com.apple.developer.team-identifier']
    require(team in profile['TeamIdentifier'] and attrs['application-identifier'] == team + '.' + bundle
            and all(profile['Entitlements'].get(k) == v for k, v in attrs.items()), 'ENTITLEMENTS_REFUSED')
    return bundle


def sign(ipa, sha256, settings, out):
    build.check_output(out, [ipa, settings])
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    signing = build.signing_settings(settings)
    bundle = json.loads(settings.read_text()).get('PRODUCT_BUNDLE_IDENTIFIER', build.BUNDLE_ID)

    def run(*arguments):
        result = subprocess.run(list(map(str, arguments)), capture_output=True)
        if result.returncode:
            with (out / 'sign-private.log').open('ab') as log:
                log.write(result.stdout + result.stderr)
            raise ValueError('LOCAL_SIGNING_FAILED')
        return result.stdout

    with tempfile.TemporaryDirectory(dir=out) as work:
        tmp = Path(work)
        app, info = extract(ipa, sha256, tmp)
        # Obtain only this team's development profile and entitlements from a small local target.
        # No signing identities, paths, provisioning profiles or credentials are shipped upstream.
        project = build.project(tmp, 'iphoneos', signing_only=True)
        run('xcodebuild', '-project', project, '-scheme', build.NAME, '-configuration', 'Release', '-sdk', 'iphoneos',
            '-derivedDataPath', tmp / 'derived', '-allowProvisioningUpdates', 'CODE_SIGNING_ALLOWED=YES', *signing, 'build')
        template = tmp / PRODUCT
        run('codesign', '--verify', '--deep', '--strict', template)
        profile = template / 'embedded.mobileprovision'
        provisioning = plistlib.loads(run('security', 'cms', '-D', '-i', profile))
        run('codesign', '-d', '--extract-certificates=' + str(tmp / 'cert'), template)
        cert = (tmp / 'cert0').read_bytes()
        identity = hashlib.sha1(cert).hexdigest().upper()  # codesign's keychain identity selector
        entitlements = run('codesign', '-d', '--entitlements', '-', '--xml', template)
        attrs = plistlib.loads(entitlements)
        info['CFBundleIdentifier'] = validate_identity(provisioning, attrs, cert, bundle)
        if bundle != build.BUNDLE_ID:
            (app / 'Info.plist').write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
        plist = tmp / 'entitlements.plist'
        plist.write_bytes(entitlements)
        shutil.copyfile(profile, app / 'embedded.mobileprovision')
        for framework in sorted((app / 'Frameworks').iterdir()):
            run('codesign', '--force', '--sign', identity, framework)
        run('codesign', '--force', '--sign', identity, '--entitlements', plist, '--generate-entitlement-der', app)
        run('codesign', '--verify', '--deep', '--strict', app)
        require(plistlib.loads(run('codesign', '-d', '--entitlements', '-', '--xml', app)) == attrs, 'SIGNATURE_REFUSED')
        package = tmp / (build.NAME + '.ipa')
        run('ditto', '-c', '-k', '--keepParent', '--norsrc', tmp / 'Payload', package)
        run('ditto', '-x', '-k', package, tmp / 'unpacked')
        checked = tmp / 'unpacked' / BASE
        run('codesign', '--verify', '--deep', '--strict', checked)
        binary = build.digest(app / build.NAME)
        require(binary == build.digest(checked / build.NAME), 'SIGNED_ARCHIVE_MISMATCH')
        receipt = dict(completed=True, signed=True, platform='iphoneos', bundleId=bundle, version=build.VERSION,
                       build=build.BUILD_NUMBER, ipaSha256=build.digest(package), appBinarySha256=binary,
                       resignedFrom=sha256, installed=False)
        (out / PRODUCT).parent.mkdir(parents=True)
        checked.rename(out / PRODUCT)
        package.rename(out / package.name)
        (out / 'build-safe.json').write_text(json.dumps(receipt, indent=2) + '\n')
        print('Verified development package:', (out / package.name).relative_to(build.REPO))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path)
    parser.add_argument('--sha256', required=True, help='published digest of the unsigned IPA')
    parser.add_argument('--signing-file', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path, help='new folder inside build/')
    args = parser.parse_args()
    os.umask(0o077)
    try:
        sign(args.ipa.resolve(), args.sha256.lower(), args.signing_file.resolve(), args.output.resolve())
    except Exception as error:
        print('Signing failed:', str(error) if isinstance(error, ValueError) else type(error).__name__, file=sys.stderr)
        sys.exit(1)
