#!/usr/bin/env python3
"""Prepare one explicitly enumerated public release without uploading anything."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile

import audit
import source_kit

ROOT = audit.build.REPO
PREFIX = 'DeepSeekHarness-' + audit.build.VERSION
IPA = PREFIX + '-unsigned.ipa'
PROJECT = PREFIX + '-project.tar.gz'
ASSETS = {IPA, PROJECT, 'THIRD_PARTY_NOTICES.txt', 'REBUILD.md', 'sources.json'}
ASSETS.update(f'{PREFIX}-sources-{name}.tar' for name in source_kit.PARTS)


def checksums(out, report):
    files = list(out.iterdir())
    if {p.name for p in files} != ASSETS or any(p.is_symlink() or not p.is_file() for p in files):
        raise ValueError('Unexpected or missing public asset')
    digests = {file.name: audit.build.digest(file) for file in sorted(files)}
    if not report['unsigned'] or not report['profileChecked'] or report['ipaSha256'] != digests[IPA]:
        raise ValueError('Public IPA differs from audit')
    (out / 'SHA256SUMS').write_text(''.join(digest + '  ' + name + '\n' for name, digest in digests.items()))


def project(path, receipt, markers):
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=ROOT)

    if git('status', '--porcelain', '--untracked-files=normal').strip():
        raise ValueError('Commit and review the project before exporting')
    commit = git('rev-parse', 'HEAD').decode().strip()
    directory = PREFIX + '/'
    subprocess.run(['git', 'archive', '--prefix=' + directory, '--format=tar.gz', '-o', path, commit],
                   cwd=ROOT, check=True)
    roots = {'appSourceSha256': 'ios/HarnessApp/App/Sources/', 'coreSha256': 'ios/HarnessApp/Sources/Core/'}
    expected = {folder + name: sha for key, folder in roots.items() for name, sha in receipt[key].items()}
    with tarfile.open(path) as tar:
        for item in tar:
            if item.isdir():
                continue
            name = item.name.removeprefix(directory)
            if (not item.isfile() or not item.name.startswith(directory) or 'build' in Path(name).parts or
                    name.endswith(('.ipa', '.p8', '.p12', '.mobileprovision', '.raw', '.xcresult', '.key'))):
                raise ValueError('Unexpected project archive member: ' + name)
            data = tar.extractfile(item).read()
            # The scanner source itself spells out the generic macOS temporary directory prefix.
            # Still compare every actual device, team, profile, repository and home marker.
            audit.check_bytes(data, [v for v in markers if v != b'/private/var/folders/'])
            if name in expected and hashlib.sha256(data).hexdigest() != expected.pop(name):
                raise ValueError('Swift source changed since build: ' + name)
    if expected:
        raise ValueError('Missing sources in project archive')
    print('Project tree', commit, flush=True)


def assemble(args):
    out = args.out.resolve()
    audit.build.check_output(out, [args.binary, args.web, args.inputs, args.notices, args.linux_inputs,
                                   args.private_profile, args.sources])
    src = args.binary / IPA
    receipt = json.loads((args.binary / 'build-safe.json').read_text())
    if (not receipt['completed'] or receipt['signed'] or receipt['platform'] != 'iphoneos' or
            audit.build.digest(src) != receipt['ipaSha256']):
        raise ValueError('Not the recorded unsigned release')
    report = audit.audit(src, args.web, args.inputs, args.notices, args.linux_inputs, args.private_profile)
    markers = audit.private_markers(args.private_profile)
    source_kit.export(args.sources, args.web, out)
    project(out / PROJECT, receipt, markers)
    shutil.copyfile(src, out / IPA)
    shutil.copyfile(Path(__file__).with_name('README.md'), out / 'REBUILD.md')
    notice = out / 'THIRD_PARTY_NOTICES.txt'
    with notice.open('wb') as file:
        for entry in json.loads((args.notices / 'index.json').read_bytes()):
            body = (args.notices / entry['file']).read_bytes()
            if hashlib.sha256(body).hexdigest() != entry['sha256']:
                raise ValueError('Notice changed')
            file.write(('=' * 76 + '\n' + entry['group'] + '\n\n').encode())
            file.write(body + b'\n')
    for name in ['REBUILD.md', 'sources.json', notice.name]:
        audit.check_bytes((out / name).read_bytes(), markers)
    checksums(out, report)
    print(json.dumps(report, sort_keys=True))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ['binary', 'sources', 'web', 'inputs', 'linux-inputs', 'notices', 'private-profile', 'out']:
        parser.add_argument('--' + arg, required=True, type=Path)
    assemble(parser.parse_args())
