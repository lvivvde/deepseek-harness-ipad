#!/usr/bin/env python3
"""Create and verify public source archives from a locked inventory. No directory walks."""
import argparse
import hashlib
import json
from pathlib import Path
import tarfile
import tempfile

import dependencies as deps

PARTS = {
    'debian': {'Debian', 'Indexes'},
    'linux': {'Kernel', 'Node', 'pnpm'},
    'executor': {'Executor'},
    'web': {'Harness', 'Git', 'Notices', 'VFS', 'Worker', 'Frontend'},
}


def verify_part(path, records):
    with tarfile.open(path, 'r:') as tar:
        for item, r in zip(tar, records, strict=True):
            if (not item.isfile() or item.name != 'sources/' + r['file'] or item.uid or item.gid
                    or item.uname or item.gname or item.mode != 0o644 or item.mtime
                    or set(item.pax_headers) - {'path'}):
                raise ValueError('Unexpected source archive entry or metadata')
            algorithm = {64: 'sha256', 128: 'sha512'}[len(r['sha'])]
            with tar.extractfile(item) as data:
                if hashlib.file_digest(data, algorithm).hexdigest() != r['sha']:
                    raise ValueError('Archive hash mismatch: ' + r['file'])


def part(base, dest, records):
    if dest.exists() or dest.is_symlink() or not records:
        raise ValueError('Use a fresh destination for a nonempty source archive')
    deps.verify(base, records)
    with tempfile.TemporaryDirectory(dir=dest.parent) as temp:
        path = Path(temp) / 'archive.tar'
        with tarfile.open(path, 'w:', format=tarfile.PAX_FORMAT) as tar:
            for r in records:
                item = tarfile.TarInfo('sources/' + r['file'])
                with (base / r['file']).open('rb') as data:
                    item.size = data.seek(0, 2)
                    data.seek(0)
                    tar.addfile(item, data)
        verify_part(path, records)
        path.replace(dest)


def export(base, web, out):
    records = sorted(deps.catalog(base, web), key=lambda r: r['file'])
    groups = [g for groups in PARTS.values() for g in groups]
    if len(groups) != len(set(groups)) or set(groups) != {r['group'] for r in records}:
        raise ValueError('Review the source kit groups')
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        raise ValueError('Use an empty output directory')
    volumes = {}
    for name, selection in PARTS.items():
        path = out / f'DeepSeekHarness-1.1.0-sources-{name}.tar'
        entries = [r for r in records if r['group'] in selection]
        part(base, path, entries)
        volumes[path.name] = entries
    (out / 'sources.json').write_text(json.dumps(volumes, indent=2, ensure_ascii=False) + '\n')
    print('Verified', len(records), 'archived files across', len(volumes), 'parts.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--web', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    export(args.directory, args.web, args.out)
