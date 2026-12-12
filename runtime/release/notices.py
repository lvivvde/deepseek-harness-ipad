#!/usr/bin/env python3
"""Collect offline notices from the same verified archives used by the public source kit."""
import argparse
import hashlib
import html
import io
import json
from pathlib import Path
import re
import subprocess
import tarfile

import dependencies as deps

ROOT = deps.RUNTIME.parent
LICENSE = re.compile(r'(?:licen[cs]e|copying|copyright|notice|third.party.notices)(?:[_.-].*)?$', re.I)
PAGE = 'https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1'


def decode(data):
    try:
        return data.decode('utf-8')
    except UnicodeError:
        return data.decode('latin1')


def combine(files):
    return '\n\n'.join(name + '\n\n' + body for name, body in sorted(files.items()))


def texts(archive, keep):
    result = {}
    with tarfile.open(archive, 'r:*') as tar:
        for entry in tar:
            name = entry.name.partition('/')[2]
            if entry.isfile() and keep(name):
                result[name] = decode(tar.extractfile(entry).read())
    return result


def license_file(name):
    return LICENSE.fullmatch(name.rsplit('/', 1)[-1]) is not None


def npm_text(name, files, credits):
    documents = {k: v for k, v in files.items() if license_file(k) and v.strip()}
    if documents:
        return combine(documents)
    if name in credits:
        return credits[name]
    for file, body in files.items():
        if file.lower().startswith('readme') and 'Permission is hereby granted' in body:
            start = body.lower().rfind('copyright', 0, body.index('Permission is hereby granted'))
            if start != -1:
                return html.unescape(body[start:])
    raise ValueError('Missing notice: ' + name)


def javascript(base, records, add):
    credits = {name: (base / 'credits' / (key + '.txt')).read_text() for name, key in {
        '@fortune-sheet/core': 'fortune-sheet', '@fortune-sheet/react': 'fortune-sheet',
        '@yarnpkg/parsers': 'yarn', '@nodable/entities': 'entities', 'saxes': 'saxes', 'xml-naming': 'xml-naming',
    }.items()}
    # Headless and serialize are published from the same xterm.js source as the UI terminal.
    xterm = texts(base / 'npm/@xterm+xterm@6.0.0.tgz', license_file)['LICENSE']
    credits.update({'@xterm/headless': xterm, '@xterm/addon-serialize': xterm})
    sections = {'VFS': '工作台 · VFS', 'Worker': 'Worker 与打包工具', 'Frontend': '前端与内嵌依赖'}
    for record in records:
        if record['group'] not in sections:
            continue
        files = texts(base / record['file'], lambda n: n == 'package.json' or n.lower().startswith('readme')
                      or license_file(n))
        package = json.loads(files['package.json'])
        name = record['name']
        if package['name'] != name or package['version'] != record['version']:
            raise ValueError('Unexpected package identity: ' + name)
        license_id = package.get('license') or package.get('licenses')
        if not license_id:
            raise ValueError('Missing license declaration: ' + name)
        body = npm_text(name, files, credits)
        add(sections[record['group']], name + ' ' + record['version'], str(license_id) + '\n\n' + body)


def copyright_for(name, docs, links):
    seen = set()
    while name in links and name not in seen:
        seen.add(name)
        name = links[name]
    if name not in docs:
        raise ValueError('Missing Debian copyright: ' + name)
    return docs[name]


def debian(inputs, add):
    docs, links, common = {}, {}, {}
    packages = []
    for entry in deps.LOCK['inputs']:
        path = inputs / entry['file']
        if not deps.verified(path, entry['sha256']):
            raise ValueError('Guest input mismatch: ' + entry['file'])
        if not entry['file'].endswith('.deb'):
            continue
        packages.append(entry)
        member = next(name for name in subprocess.check_output(['ar', '-t', str(path)], text=True).splitlines()
                      if name.startswith('data.tar.'))
        archive = subprocess.check_output(['ar', '-p', str(path), member])
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            for item in tar:
                name = item.name.removeprefix('./')
                match = re.fullmatch('usr/share/doc/([^/]+)(/copyright)?', name)
                if match and item.issym():
                    links[match[1]] = item.linkname
                elif match and match[2] and item.isfile():
                    docs[match[1]] = decode(tar.extractfile(item).read())
                elif item.isfile() and name.startswith('usr/share/common-licenses/'):
                    common[name.split('/')[-1]] = decode(tar.extractfile(item).read())
    for entry in packages:
        name = entry['package']
        notice = copyright_for(name, docs, links)
        add('Debian 13', name + ' ' + entry['version'], 'Source: ' + entry['source'] + '\n\n' + notice)
    for name, body in common.items():
        add('Debian · 通用许可证', name, body)


def executor_texts(archive, required, prefix):
    """Obtain licenses and permissive source headers without consulting a mutable build tree."""
    docs, headers = {}, {}
    with tarfile.open(archive, 'r:*') as tar:
        for entry in tar:
            name = entry.name.partition('/')[2]
            if not entry.isfile():
                continue
            if name in required:
                docs[name] = decode(tar.extractfile(entry).read())
            if prefix is None or not name.startswith(prefix) or not name.lower().endswith(('.c', '.h', '.inc', '.s')):
                continue
            top = decode(tar.extractfile(entry).read(16384))
            for block in re.findall(r'/\*.*?\*/', top, re.S):
                if re.search('Redistribution and use|Permission is hereby granted|Permission to use, copy', block, re.I):
                    headers.setdefault(block, name)
    if set(docs) != set(required):
        raise ValueError('Missing executor notices in ' + archive.name)
    return docs, '\n\n'.join(name + '\n' + block for block, name in sorted(headers.items(), key=lambda row: row[1]))


def executor(base, add):
    components = [
        ('QEMU 10.0.12-utm', 'qemu-10.0.12-utm.tar.xz', ['LICENSE', 'COPYING', 'COPYING.LIB'], ''),
        ('GLib 2.83.0', 'glib-2.83.0.tar.xz', ['LICENSES/LGPL-2.1-or-later.txt'], 'glib/'),
        ('libslirp 4.9.1', 'libslirp-v4.9.1.tar.gz', ['COPYRIGHT'], 'src/'),
        ('libucontext', 'libucontext.tar.gz', ['LICENSE'], None),
        ('libfdt', 'dtc.tar.gz', ['README.license', 'BSD-2-Clause'], 'libfdt/'),
        ('PCRE2 10.44', 'pcre2-10.44.tar.bz2', ['LICENCE'], None),
        ('proxy-libintl', 'proxy-libintl.tar.gz', ['COPYING'], None),
    ]
    for title, filename, required, prefix in components:
        docs, headers = executor_texts(base / 'cache' / filename, required, prefix)
        if filename == 'proxy-libintl.tar.gz':
            docs['libintl.c'] = 'Copyright (C) 2008 Tor Lillqvist'
        if 'COPYING.LIB' in docs:
            add('App', 'LibXDiff', docs.pop('COPYING.LIB'))
        add('Linux 执行器', title, combine(docs))
        if headers:
            add('执行器 · 源文件声明', title + ' · Copyright', headers)


def collect(base, inputs, web, out):
    records = deps.catalog(base, web)
    deps.verify(base, records)
    entries = []

    def add(group, title, body):
        if not body.strip() or '\x00' in body:
            raise ValueError('Empty or invalid notice: ' + title)
        entries.append((group, title, body))

    add('App', 'DeepSeek Harness for iPad', (ROOT / 'LICENSE').read_text() + '\n\n' + PAGE + '''

Independent community port. No endorsement by the upstream authors is implied.
The project-specific code is MIT-licensed. Individual components retain their own licenses.
The combined executable with its GPLv2 components is distributed under GPLv2.
You may modify, rebuild and relink the application, and reverse engineer it to debug
your modifications. The corresponding source and installation instructions are
available beside the unsigned IPA at the URL above. No warranty is provided.

See the release notes and source kit for changes to the upstream Worker, web frontend,
Git port, executor and guest image. Development and transitive package notices are
included conservatively. Inclusion in this list does not imply a package runs on iPad.
''')
    harness = texts(base / 'extras/deepseek-harness-0.2.0-rc.2.tar.gz',
                    lambda n: n == 'LICENSE' or n.startswith('vendor/') and license_file(n))
    add('App', 'DeepSeek Harness 0.2.0-rc.2 · upstream', combine(harness))
    git = texts(base / 'extras/git-2.54.0.tar.xz', lambda n: n == 'COPYING')
    git_notices = {}
    for path in sorted((deps.RUNTIME / 'native-git').glob('native-git*.js')):
        header = re.match(r'/\*.*?\*/', path.read_text(), re.S)
        if header:
            git_notices[path.name] = header[0]
    add('App', 'Git 2.54.0 · native read-only port', combine(git_notices) + '\n\n' + git['COPYING'])
    montserrat = web / 'assets/fonts/Montserrat-OFL.txt'
    add('App', 'Montserrat', montserrat.read_text())
    node = texts(base / 'sources/node' / (deps.NODE + '.tar.xz'), lambda n: n == 'LICENSE')
    add('Linux', deps.NODE, node['LICENSE'])
    add('Linux', 'pnpm ' + deps.HARNESS['node_modules/pnpm']['version'], combine(texts(base / 'cache/pnpm.tgz', license_file)))
    kernel = texts(base / 'sources/kernel/linux-6.18.tar.xz',
                   lambda n: n == 'COPYING' or n.startswith(('LICENSES/preferred/', 'LICENSES/exceptions/')))
    add('Linux', 'Linux ' + deps.LOCK['kernelRelease'], combine(kernel))
    executor(base, add)
    javascript(base, records, add)
    debian(inputs, add)
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        raise ValueError('Use an empty notices directory')
    index = []
    for i, (group, title, body) in enumerate(sorted(entries), 1):
        filename = f'{i:04}.txt'
        data = (title + '\n\n' + body.rstrip() + '\n').encode('utf-8')
        (out / filename).write_bytes(data)
        index.append(dict(title=title, group=group, file=filename, sha256=hashlib.sha256(data).hexdigest()))
    (out / 'index.json').write_text(json.dumps(index, indent=2, ensure_ascii=False) + '\n')
    print('Collected', len(index), 'notices.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path, help='verified dependency cache')
    parser.add_argument('--inputs', type=Path, required=True, help='pinned Debian and boot inputs')
    parser.add_argument('--web', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    collect(args.directory, args.inputs, args.web, args.out)
