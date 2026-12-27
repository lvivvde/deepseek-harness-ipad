#!/usr/bin/env python3
"""Build the Git used by the native differential tests from the release source lock."""
import argparse
from pathlib import Path
import subprocess
import tempfile

import dependencies


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fetch', action='store_true', help='download the pinned Git archive if needed')
    args = parser.parse_args()
    sources = Path('build/sources').resolve()
    record, = (item for item in dependencies.extras() if item['group'] == 'Git')
    dependencies.obtain(sources, record, fetch=args.fetch)
    archive = sources / record['file']
    # Keep the reference binary outside the app and the isolated repository fixtures.
    output = Path('build/test-git/git')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as work:
        subprocess.run(['tar', '-xf', archive, '--strip-components=1', '-C', work], check=True)
        subprocess.run(['make', '-s', '-j4', 'NO_GETTEXT=1', 'NO_CURL=1', 'NO_OPENSSL=1',
                        'NO_EXPAT=1', 'NO_TCLTK=1', 'NO_PERL=1', 'NO_PYTHON=1', 'git'],
                       cwd=work, check=True)
        binary = Path(work) / 'git'
        subprocess.run([binary, '--version'], check=True)
        binary.replace(output)


if __name__ == '__main__':
    main()
