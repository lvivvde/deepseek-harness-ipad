#!/usr/bin/env python3
"""Verify the exported public ZIP itself, without trusting its extension or its build receipt."""
import argparse
from collections import Counter
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import plistlib
import re
import stat
import struct
import subprocess
import tarfile
import zipfile

import dependencies as deps
from stage_executor import EXPECTED, install_name

spec = importlib.util.spec_from_file_location('app_build', Path(__file__).parents[1] / 'app/build.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

BASE = 'Payload/' + build.NAME + '.app/'
STATIC = {'Info.plist', 'PkgInfo', 'Assets.car', 'AppIcon60x60@2x.png', 'AppIcon76x76@2x~ipad.png'}
PRIVATE = (b'-----BEGIN ' + rb'(?:EC |RSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----\s+[a-zA-Z0-9+/]{36,}'
           rb'|sk-[A-Za-z0-9_-]{28,}|gh[pousr]_[A-Za-z0-9]{32,}')


def require(allowed, reason):
    if not allowed:
        raise ValueError(reason)


def safe_name(name):
    parts = name.removesuffix('/').split('/')
    require(all(part and not part.startswith('.') and part.casefold() not in
                {'_codesignature', 'coderesources', 'token-private', 'probe-token', 'user.raw'}
                for part in parts), 'Invalid ZIP path')
    require('\\' not in name and not name.lower().endswith(('.p12', '.p8', '.mobileprovision', '.provisionprofile')),
            'Signing material or invalid ZIP path')


def public_match(data, position):
    # mke2fs uses 4 KiB blocks for this image. Verify the complete block and offset,
    # not a variable name, file path, broad exception or a key prefix.
    start = position // 4096 * 4096
    return (hashlib.sha256(data[start:start + 4096]).digest(), position - start)


def upstream_matches(directory):
    # These exact, locked inputs contain public GnuTLS self tests, OpenSSH algorithm
    # names and a Node changelog URL. Preserve their original bytes and multiplicity.
    matches = Counter()
    names = {'libgnutls30t64.deb', 'openssh-client.deb', 'libssh2-1t64.deb', deps.NODE + '-linux-arm64.tar.xz'}
    for item in deps.LOCK['inputs']:
        if item['file'] not in names:
            continue
        path = directory / item['file']
        require(deps.verified(path, item['sha256']), 'Guest source mismatch')
        if path.suffix == '.deb':
            stream = subprocess.check_output(['ar', '-p', str(path), 'data.tar.xz'])
            archive = tarfile.open(fileobj=io.BytesIO(stream))
        else:
            archive = tarfile.open(path)
        with archive:
            for entry in archive:
                if not entry.isfile() or (path.suffix != '.deb' and not entry.name.endswith('/CHANGELOG.md')):
                    continue
                content = archive.extractfile(entry).read()
                matches.update(public_match(content, hit.start()) for hit in re.finditer(PRIVATE, content))
    return matches


def check_bytes(data, sensitive, approved=None, overlap=0):
    require(not any(needle and needle in data for needle in sensitive), 'Personal build identifier detected')
    for hit in re.finditer(PRIVATE, data):
        if hit.end() <= overlap:
            continue
        location = public_match(data, hit.start())
        require(approved is not None and approved[location] > 0, 'Credential pattern detected')
        approved[location] -= 1


def check_module(data):
    for name in re.findall(rb'^//# sourceURL=(.+)$', data, re.M):
        require(not name.startswith((b'/', b'file:')) and b'..' not in name.split(b'/') and b'\\' not in name,
                'Debugger path exposes a build location')


def private_markers(profile=None):
    # Use personal identifiers for equality checks only, never in diagnostics or receipts.
    markers = [str(Path.home()).encode(), str(build.REPO).encode(), b'/private/var/folders/']
    if profile:
        decoded = subprocess.run(['security', 'cms', '-D', '-i', str(profile)], capture_output=True, check=True)
        data = plistlib.loads(decoded.stdout)
        for value in data['TeamIdentifier'] + data['ProvisionedDevices'] + [data['UUID']]:
            markers.extend((value.encode(), value.encode('utf-16-le')))
        markers.extend(data['DeveloperCertificates'])
    return markers


def macho(data):
    """The public app is thin arm64 iOS. No signatures (even ad hoc) or non-bundle imports."""
    require(len(data) >= 32, 'Truncated Mach-O')
    magic, cpu, _, kind, count, length, _, _ = struct.unpack_from('<8I', data)
    require(magic == 0xfeedfacf and cpu == 0x100000c and kind in {2, 6} and length <= len(data) - 32,
            'Unexpected Mach-O')
    offset, imports, ios = 32, set(), False
    for _ in range(count):
        require(offset + 8 <= 32 + length, 'Malformed Mach-O command')
        command, size = struct.unpack_from('<II', data, offset)
        require(8 <= size <= 32 + length - offset, 'Malformed Mach-O length')
        require(command != 0x1d, 'Embedded signature detected')
        if command == 0x32:
            ios = size >= 24 and struct.unpack_from('<I', data, offset + 8)[0] == 2
        if command in (0xc, 0x80000018, 0x8000001f, 0x80000023, 0x8000001c):
            start = struct.unpack_from('<I', data, offset + 8)[0]
            require(12 <= start < size, 'Malformed Mach-O import')
            library = data[offset + start:offset + size].split(b'\0', 1)[0].decode()
            if not library.startswith(('/usr/lib/', '/System/Library/')):
                if command == 0x8000001c:
                    require(library == '@executable_path/Frameworks', 'Unknown run path')
                else:
                    imports.add(library)
        offset += size
    require(offset == 32 + length and ios, 'Unexpected Mach-O platform')
    return imports


def scan(stream, sensitive, approved=None):
    digest = hashlib.sha256()
    previous = b''
    while data := stream.read(2 << 20):
        digest.update(data)
        joined = previous + data
        check_bytes(joined, sensitive, approved, len(previous))
        previous = joined[-4096:]
    return digest.hexdigest()


def audit(ipa, web, inputs, notices, linux_inputs, profile=None):
    published = upstream_matches(linux_inputs)
    known_count = sum(published.values())
    sensitive = private_markers(profile)
    receipt = build.validate_web(web)
    guest = build.validate_inputs(inputs)
    build.validate_notices(notices)
    files = build.bundled_inputs(guest, build.validate_initramfs(inputs / 'initramfs.gz'))
    expected = {'LinuxInputs/' + n: digest for n, digest in files.items()}
    expected.update({'Web/' + name: digest for name, digest in receipt['files'].items()})
    expected['Web/web-receipt.json'] = build.digest(web / 'web-receipt.json')
    expected.update({'Notices/' + f.name: build.digest(f) for f in notices.iterdir()})
    programs = {build.NAME: set()}
    plists = {}
    for binary, linked in EXPECTED.items():
        directory = f'Frameworks/{binary}.framework/'
        programs[directory + binary] = {install_name(item) for item in linked}
        plists[directory + 'Info.plist'] = binary
    allowed = set(expected) | STATIC | programs.keys() | plists.keys()
    directories = {'qemu/'}
    for name in allowed:
        directories.update(str(p) + '/' for p in Path(name).parents if str(p) != '.')
    with zipfile.ZipFile(ipa) as archive:
        require(not archive.comment and len(archive.infolist()) < 10000, 'Unexpected ZIP metadata')
        seen = set()
        for item in archive.infolist():
            safe_name(item.filename)
            require(item.filename.startswith(BASE), 'File outside Payload')
            name = item.filename[len(BASE):]
            require(not item.extra and not item.comment and name.casefold() not in seen, 'Duplicate file or metadata')
            seen.add(name.casefold())
            require(item.file_size < 1024 ** 3 and not item.flag_bits & 1, 'Invalid ZIP entry')
            if item.is_dir():
                require(name in directories and item.file_size == 0 and stat.S_ISDIR(item.external_attr >> 16),
                        'Unexpected directory')
                continue
            require(stat.S_ISREG(item.external_attr >> 16) and name in allowed, 'Unexpected resource')
            require(bool((item.external_attr >> 16) & 0o111) == (name in programs), 'Invalid executable mode: ' + name)
            allowed.remove(name)
            with archive.open(item) as stream:
                try:
                    digest = scan(stream, sensitive, published if name == "LinuxInputs/system.raw" else None)
                except ValueError as exc:
                    raise ValueError(str(exc) + ' in ' + name) from exc
            if name in expected:
                require(expected[name] == digest, 'Resource changed: ' + name)
            if name in programs:
                require(macho(archive.read(item)) == programs[name], 'Unexpected dynamic library: ' + name)
            if name in plists:
                require(plistlib.loads(archive.read(item))['CFBundleExecutable'] == plists[name], 'Framework identity')
        require(not allowed and 'qemu/' in seen, 'Missing release files')
        info = plistlib.loads(archive.read(BASE + 'Info.plist'))
        require(info['CFBundleIdentifier'] == build.BUNDLE_ID and info['CFBundleExecutable'] == build.NAME
                and info['CFBundleShortVersionString'] == build.VERSION and info['CFBundleVersion'] == build.BUILD_NUMBER
                and info['UIDeviceFamily'] == [2], 'App identity mismatch')
        require('CFBundleIcons~ipad' in info, 'Missing App icon')
        with tarfile.open(fileobj=io.BytesIO(archive.read(BASE + 'Web/vfs-image.tar.gz'))) as tar:
            for item in tar:
                if item.isfile():
                    content = tar.extractfile(item).read()
                    check_bytes(content, sensitive)
                    if item.name.endswith(('.js', '.mjs', '.cjs')):
                        check_module(content)
                    require(not item.name.endswith(('.node', '.dylib', '.so', '.exe', '.dll')), 'Native module in VFS')
    require(not any(published.values()), 'Guest image does not match published upstream inputs')
    return dict(ipaSha256=build.digest(ipa), bytes=ipa.stat().st_size, binaries=len(programs),
                notices=len(json.loads((notices / 'index.json').read_text())), vfs=receipt['packages'],
                unsigned=True, profileChecked=bool(profile), publicMatches=known_count)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path)
    for flag in ('--web', '--inputs', '--notices', '--linux-inputs'):
        parser.add_argument(flag, type=Path, required=True)
    parser.add_argument('--private-profile', type=Path, help='local-only comparison, never copied or printed')
    args = parser.parse_args()
    print(json.dumps(audit(args.ipa, args.web, args.inputs, args.notices, args.linux_inputs, args.private_profile)))
