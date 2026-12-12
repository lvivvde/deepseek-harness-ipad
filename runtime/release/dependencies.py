#!/usr/bin/env python3
"""Resolve the release inputs from the actual VFS, reviewed locks and upstream source catalogs.

Caches are untrusted. Only catalogued files with the expected hash can enter a source archive.
The default is an offline check. --fetch downloads missing content over HTTPS without executing it.
"""
import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import lzma
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
RUNTIME = HERE.parent
LOCK = json.loads((RUNTIME / 'inputs.lock.json').read_text())
HARNESS = json.loads((RUNTIME / 'harness-package-lock.json').read_text())['packages']
WORKER = json.loads((RUNTIME / 'worker-dependencies/package-lock.json').read_text())['packages']
UPSTREAM = '639ed015397290b3745d163aafe02ffee4aa3f84'
ALPINE = 'https://raw.githubusercontent.com/alpinelinux/aports/v3.23.6/main/linux-lts/'
DEBIAN = 'https://snapshot.debian.org/archive/debian/' + LOCK['debianSnapshot'] + '/'
NODE = 'node-v' + LOCK['nodeVersion']
NODE_DIST = 'https://nodejs.org/dist/v' + LOCK['nodeVersion'] + '/'


def verified(path, expected):
    if not path.is_file():
        return False
    method = {64: 'sha256', 128: 'sha512'}[len(expected)]
    with path.open('rb') as src:
        return hashlib.file_digest(src, method).hexdigest() == expected


def obtain(folder, record, fetch=False):
    relative = record['file']
    path = folder / relative
    if (not re.fullmatch(r'[a-zA-Z0-9@.+_~:/-]+', relative) or '..' in relative or relative.startswith('/')
            or path.resolve() != folder.resolve() / relative):
        raise ValueError('Invalid source path: ' + relative)
    if verified(path, record['sha']):
        return
    if not fetch:
        raise ValueError('Source missing or hash mismatch: ' + relative)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent) as temporary:
        part = Path(temporary.name)
        for url in record['urls']:
            rc = subprocess.run(['curl', '--proto', '=https', '--proto-redir', '=https', '-fsL', '--retry', '2',
                                 '--connect-timeout', '20', '--max-time', '600', '--output', str(part), url]).returncode
            if not rc and verified(part, record['sha']):
                # Keep the temporary name for NamedTemporaryFile's cleanup.
                staged = path.with_suffix(path.suffix + '.verified')
                if staged.exists() or staged.is_symlink():
                    raise ValueError('Unexpected staging path: ' + relative)
                staged.hardlink_to(part)
                staged.replace(path)
                return
    raise ValueError('Download failed or hash mismatch: ' + relative)


def vfs_packages(image):
    result = set()
    with tarfile.open(image, 'r:gz') as tar:
        for item in tar:
            if item.isfile() and re.fullmatch(r'(node_modules/(?:@[^/]+/)?[^/]+/)+package.json', item.name):
                meta = json.load(tar.extractfile(item))
                result.add(meta['name'] + '@' + meta['version'])
    return result


def sri(value):
    kind, data = value.split('-', 1)
    if kind not in ('sha256', 'sha512'):
        raise ValueError('Weak dependency integrity field')
    return base64.b64decode(data, validate=True).hex()


def javascript(web):
    vfs = vfs_packages(web / 'vfs-image.tar.gz')
    manifest = json.loads((web / 'web-receipt.json').read_text())
    if len(vfs) != manifest['packages'] or manifest['harnessVersion'] != LOCK['harnessVersion']:
        raise ValueError('Review the changed frontend or VFS inventory')
    found = {}

    def add(name, version, integrity, url, group):
        key = name + '@' + version
        record = dict(file='npm/' + key.replace('/', '+') + '.tgz', name=name, version=version,
                      sha=sri(integrity), urls=[url], group=group)
        if found.setdefault(key, record)['sha'] != record['sha']:
            raise ValueError('Conflicting locked packages: ' + key)

    # Include the Worker runtime/tooling closure and the frontend-specific build inputs as a
    # conservative supplement. The CLI's optional platform binaries are not part of this App.
    for lock, group in [(HARNESS, 'VFS'), (WORKER, 'Worker')]:
        for location, pkg in lock.items():
            if not location:
                continue
            name = pkg.get('name', location.split('node_modules/')[-1])
            key = name + '@' + pkg['version']
            if group == 'VFS' and key not in vfs and name != '@deepseek-ai/dsh-web-frontend':
                continue
            add(name, pkg['version'], pkg['integrity'], pkg['resolved'], group if key in vfs else 'Worker')
    if not vfs <= found.keys():
        raise ValueError('Unpinned VFS packages: ' + str(sorted(vfs - found.keys())))
    for key, meta in json.loads((HERE / 'frontend-sources.json').read_text()).items():
        name, version = key.rsplit('@', 1)
        default = 'https://registry.npmjs.org/' + name + '/-/' + name.split('/')[-1] + '-' + version + '.tgz'
        add(name, version, meta['integrity'], meta.get('tarball', default), 'Frontend')
    return list(found.values())


def indexes():
    # The Debian trixie 13.7 release index is pinned after gpgv verification. Preserve the
    # signed InRelease and the exact Sources index with the release so anyone can recheck it.
    return [
        dict(file='cache/InRelease', group='Indexes',
             sha='0584fba32e13e0ab8285fb16c27adea1ec03a73669c18702821094fd6ca86675',
             urls=[DEBIAN + 'dists/trixie/InRelease']),
        dict(file='cache/Sources.xz', group='Indexes',
             sha='6002f81f463a2d976d84b34170367cc16da2d60bd0ba9ab9d868d6e1c1a935d9',
             urls=[DEBIAN + 'dists/trixie/main/source/Sources.xz']),
        dict(file='cache/alpine-APKBUILD', group='Indexes',
             sha='e0d8b2edb19a954d7faa665f6641749ef8a37408daadc3ed09477c2a3857ce48',
             urls=[ALPINE + 'APKBUILD']),
        dict(file='cache/node-sha256', group='Indexes',
             sha='f410428039e2c922a14058df067a4482691c9304a5c01a75847f9f3f2d3307f6',
             urls=[NODE_DIST + 'SHASUMS256.txt']),
    ]


def debian_sources(index, inputs):
    required = {}
    for item in inputs:
        if not item['file'].endswith('.deb'):
            continue
        package = re.fullmatch(r'([\w.+-]+)(?: \(([^() ]+)\))?', item['source'])
        if not package:
            raise ValueError('Unrecognized Debian source: ' + item['source'])
        key = package[1], package[2] or item['version']
        required.setdefault(key, []).append(item['package'])
    result = []
    for entry in index.split('\n\n'):
        # Only parse the source records we need, not the very long Package-List fields.
        first = entry.split('\n', 1)[0].removeprefix('Package: ')
        if first not in {name for name, _ in required}:
            continue
        fields = dict(re.findall(r'^(\S+): (.*)$', entry, re.M))
        key = fields.get('Package'), fields.get('Version')
        if key not in required:
            continue
        files = re.findall(r'^ ([a-f0-9]{64}) +(\d+) +(\S+)$', entry, re.M)
        if len(files) < 2 or not any(file.endswith('.dsc') for _, _, file in files):
            continue
        binaries = required.pop(key)
        for checksum, _, filename in files:
            path = fields['Directory'] + '/' + filename
            result.append(dict(file='sources/debian/' + path, sha=checksum, group='Debian',
                               urls=['https://deb.debian.org/debian/' + path, DEBIAN + path],
                               package=key[0], version=key[1], binaries=binaries))
    if required:
        raise ValueError('Missing sources: ' + str(sorted(required)))
    return result


def guest(base):
    cache = base / 'cache'
    index = cache / 'Sources.xz'
    entry = f"{indexes()[1]['sha']} {index.stat().st_size} main/source/Sources.xz"
    if entry not in (cache / 'InRelease').read_text():
        raise ValueError('Source index does not match signed Debian release')
    with lzma.open(index, 'rt') as stream:
        sources = debian_sources(stream.read(), LOCK['inputs'])
    apk = (cache / 'alpine-APKBUILD').read_text()
    version = re.search(r'^pkgver=(.+)$', apk, re.M)[1]
    release = re.search(r'^pkgrel=(\d+)$', apk, re.M)[1]
    if f'{version}-{release}-virt' != LOCK['kernelRelease']:
        raise ValueError('Kernel version mismatch')
    sources.append(dict(file='sources/kernel/APKBUILD', sha=indexes()[2]['sha'], group='Kernel',
                        urls=[ALPINE + 'APKBUILD']))
    for sha, file in re.findall(r'^([a-f0-9]{128})  (\S+)$', apk, re.M):
        url = ALPINE + file
        if file.endswith('.xz'):
            url = 'https://cdn.kernel.org/pub/linux/kernel/v6.x/' + file.replace('.patch.xz', '.xz')
        sources.append(dict(file='sources/kernel/' + file, sha=sha, group='Kernel', urls=[url]))
    filename = NODE + '.tar.xz'
    sha = next(row.split()[0] for row in (cache / 'node-sha256').read_text().splitlines()
               if row.endswith(' ' + filename))
    sources.append(dict(file='sources/node/' + filename, sha=sha, group='Node', urls=[NODE_DIST + filename]))
    return sources


def catalog(base, web, fetch=False):
    verify(base, indexes(), fetch)
    executors = [dict(file='cache/' + r['file'], sha=r['sha256'], urls=[r['url']], group='Executor')
                 for r in json.loads((HERE / 'executor-sources.json').read_text())]
    credits = [dict(file='credits/' + name + '.txt', sha=r['sha256'], urls=[r['url']], group='Notices')
               for name, r in json.loads((HERE / 'credits.json').read_text()).items()]
    return indexes() + extras() + executors + credits + guest(base) + javascript(web)


def extras():
    pnpm = HARNESS['node_modules/pnpm']
    return [
        dict(file='extras/deepseek-harness-0.2.0-rc.2.tar.gz', group='Harness',
             sha='bbc09e888e1df3aa37be049abdb7720951e76442d21e5432365d87a465d628f1',
             urls=['https://codeload.github.com/deepseek-ai/deepseek-harness/tar.gz/' + UPSTREAM]),
        dict(file='extras/git-2.54.0.tar.xz', group='Git',
             sha='f689162364c10de79ef89aa8dbf48731eb057e34edbbd20aca510ce0154681a3',
             urls=['https://www.kernel.org/pub/software/scm/git/git-2.54.0.tar.xz']),
        dict(file='cache/pnpm.tgz', group='pnpm', sha=sri(pnpm['integrity']), urls=[pnpm['resolved']]),
    ]


def verify(base, records, fetch=False):
    def check(record):
        try:
            obtain(base, record, fetch)
        except ValueError as error:
            return str(error)
    if len({r['file'].casefold() for r in records}) != len(records):
        raise ValueError('Duplicate input path')
    with ThreadPoolExecutor(6) as pool:
        errors = [e for e in pool.map(check, records) if e]
    if errors:
        raise ValueError('\n'.join(errors))
    print('Verified', len(records), 'source inputs.', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--web', type=Path, required=True)
    parser.add_argument('--fetch', action='store_true')
    args = parser.parse_args()
    verify(args.directory, catalog(args.directory, args.web, args.fetch), args.fetch)
