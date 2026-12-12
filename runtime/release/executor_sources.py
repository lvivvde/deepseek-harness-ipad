#!/usr/bin/env python3
"""Download when requested and verify the pinned sources before compiling iPad frameworks."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

LOCK = Path(__file__).with_name('executor-sources.json')


def verify(folder, fetch=False):
    folder.mkdir(parents=True, exist_ok=True)
    for entry in json.loads(LOCK.read_text()):
        target = folder / entry['file']
        if target.parent != folder or target.is_symlink():
            raise ValueError('UNSAFE_SOURCE_PATH')
        if not target.exists() and fetch:
            part = target.with_suffix(target.suffix + '.partial')
            subprocess.run(['curl', '-fsSL', '--proto', '=https', '--retry', '3', '--output', str(part),
                            entry['url']], check=True)
            if digest(part) != entry['sha256']:
                raise ValueError('Downloaded source mismatch: ' + target.name)
            part.replace(target)
        if not target.is_file() or digest(target) != entry['sha256']:
            raise ValueError('Missing or incorrect executor source: ' + target.name)


def digest(path):
    with path.open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--fetch', action='store_true')
    args = parser.parse_args()
    verify(args.directory, args.fetch)
