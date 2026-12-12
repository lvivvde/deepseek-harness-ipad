#!/usr/bin/env python3
"""Build the three iPad frameworks from build-executor.sh output and check their imports."""
import argparse
import hashlib
import json
import plistlib
from pathlib import Path
import re
import shutil
import subprocess

QEMU = 'qemu-aarch64-softmmu'
GLIB = 'glib-2.0.0'
SLIRP = 'slirp.0'
EXPECTED = {QEMU: {GLIB, SLIRP}, GLIB: set(), SLIRP: {GLIB}}


def tool(name, *arguments):
    return subprocess.check_output(['xcrun', name, *map(str, arguments)], text=True)


def imports(binary):
    return [line.strip().split(' (', 1)[0] for line in tool('otool', '-L', binary).splitlines()[1:]]


def install_name(name):
    return f'@rpath/{name}.framework/{name}'


def stage(work):
    output = work / 'executor'
    frameworks = output / 'Frameworks'
    frameworks.mkdir(parents=True)
    records = []
    for name, expected in EXPECTED.items():
        source = work / ('qemu-obj' if name == QEMU else 'libs/lib') / f'lib{name}.dylib'
        wrapper = frameworks / f'{name}.framework'
        wrapper.mkdir()
        binary = wrapper / name
        shutil.copyfile(source, binary)
        binary.chmod(0o755)
        subprocess.run(['codesign', '--remove-signature', str(binary)], capture_output=True)
        changes = ['-id', install_name(name)]
        for path in re.findall(r'cmd LC_RPATH\s+cmdsize \d+\s+path (.+?) \(offset', tool('otool', '-l', binary)):
            changes.extend(['-delete_rpath', path])
        dependencies = set()
        for path in imports(binary)[1:]:
            if path.startswith(('/usr/lib/', '/System/Library/')):
                continue
            dependency = Path(path).name.removeprefix('lib').removesuffix('.dylib')
            if dependency not in expected:
                raise ValueError('EXECUTOR_UNKNOWN_DEPENDENCY')
            dependencies.add(dependency)
            changes.extend(['-change', path, install_name(dependency)])
        if dependencies != expected:
            raise ValueError('EXECUTOR_IMPORTS_MISSING')
        tool('install_name_tool', *changes, binary)
        tool('strip', '-x', '-S', binary)
        if not re.search(r'platform\s+IOS\b', tool('vtool', '-show-build', binary)):
            raise ValueError('EXECUTOR_WRONG_PLATFORM')
        if name == QEMU:
            exports = tool('nm', '-gU', binary)
            for symbol in ('_qemu_init', '_qemu_main_loop', '_qemu_cleanup'):
                if not re.search(rf'\b{symbol}$', exports, re.M):
                    raise ValueError('EXECUTOR_ENTRY_MISSING')
        actual = {entry for entry in imports(binary) if not entry.startswith(('/usr/lib/', '/System/Library/'))}
        if actual != {install_name(dep) for dep in expected | {name}}:
            raise ValueError('EXECUTOR_IMPORTS_REFUSED')
        info = {
            'CFBundleExecutable': name, 'CFBundleName': name, 'CFBundlePackageType': 'FMWK',
            'CFBundleIdentifier': 'org.lvivvde.harness.' + name, 'CFBundleInfoDictionaryVersion': '6.0',
            'CFBundleShortVersionString': '1.0', 'CFBundleVersion': '1', 'MinimumOSVersion': '16.0',
            'CFBundleSupportedPlatforms': ['iPhoneOS'],
        }
        (wrapper / 'Info.plist').write_bytes(plistlib.dumps(info))
        with binary.open('rb') as file:
            digest = hashlib.file_digest(file, 'sha256').hexdigest()
        records.append({'framework': wrapper.name, 'sha256': digest, 'binaryBytes': binary.stat().st_size})
    (output / 'frameworks.json').write_text(json.dumps({
        'qemuSource': 'v10.0.12-utm', 'target': 'aarch64-softmmu', 'interpreter': 'tcti',
        'frameworks': records,
    }, indent=2) + '\n')
    print('Verified iPad executor with', len(records), 'frameworks.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work', type=Path)
    stage(parser.parse_args().work.resolve())
