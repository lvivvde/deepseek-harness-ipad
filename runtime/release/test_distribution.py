import hashlib
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest

import dependencies


class DistributionTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.workspace = Path(tmp.name)

    def testInventoryUsesEffectiveVFSPackagesInsteadOfDevelopmentTree(self):
        image = self.workspace / 'vfs.tar.gz'
        with tarfile.open(image, 'w:gz') as tar:
            for path, name in [('a', 'a'), ('a/node_modules/@org/b', '@org/b'), ('a/templates/demo', 'demo')]:
                data = json.dumps(dict(name=name, version='1.0.0')).encode()
                item = tarfile.TarInfo('node_modules/' + path + '/package.json')
                item.size = len(data)
                tar.addfile(item, io.BytesIO(data))
        self.assertEqual(dependencies.vfs_packages(image), {'a@1.0.0', '@org/b@1.0.0'})

    def testInputsRequireExactBytesAndCannotReferenceExternalFiles(self):
        file = self.workspace / 'input'
        file.write_bytes(b'test')
        sha = hashlib.sha256(b'test').hexdigest()
        record = dict(file='input', sha=sha)
        dependencies.obtain(self.workspace, record)
        file.write_bytes(b'modified')
        with self.assertRaisesRegex(ValueError, 'mismatch'):
            dependencies.obtain(self.workspace, record)
        for name in ['../input', '/input', 'via-link']:
            if name == 'via-link':
                (self.workspace / name).symlink_to(file)
            with self.assertRaisesRegex(ValueError, 'path'):
                dependencies.obtain(self.workspace, dict(record, file=name))

    def testSourceLookupRequiresEachPackageAndExactSourceVersionIncludingBinNMU(self):
        binary = {'file': 'test.deb', 'package': 'test', 'source': 'libtest (1:2.3)', 'version': '1:2.3+b1'}
        index = 'Package: libtest\nVersion: 1:2.3\nDirectory: pool/main/libt/libtest\nChecksums-Sha256:\n'
        for suffix in ('dsc', 'orig.tar.xz', 'debian.tar.xz'):
            index += ' ' + ('a' * 64) + ' 10 libtest_2.3.' + suffix + '\n'
        result = dependencies.debian_sources(index, [binary])
        self.assertEqual(len(result), 3)
        self.assertEqual(result[0]['binaries'], ['test'])
        self.assertEqual(result[0]['version'], '1:2.3')
        with self.assertRaisesRegex(ValueError, 'Missing sources'):
            dependencies.debian_sources(index.replace('1:2.3', '1:2.4'), [binary])
        with self.assertRaisesRegex(ValueError, 'Missing sources'):
            dependencies.debian_sources(index.split('Checksums-Sha256:')[0], [binary])

    def testNoticeBuilderFailsClosedWhenNoCopyrightTextIsAvailable(self):
        import notices
        self.assertIn('Copyright', notices.npm_text('pkg', {'LICENSE': 'Copyright Example'}, {}))
        self.assertIn('Copyright nested', notices.npm_text('pkg', {
            'LICENSE': 'Copyright Example', 'assets/LICENSE_FONTS': 'Copyright nested'}, {}))
        with self.assertRaisesRegex(ValueError, 'Missing notice'):
            notices.npm_text('pkg', {'package.json': '{"license":"MIT"}'}, {})

    def testCopyrightLinksResolveInsideDebianDocsOnly(self):
        import notices
        self.assertEqual(notices.copyright_for('dependent', {'base': 'notice'}, {'dependent':'base'}), 'notice')
        for unresolved in ['../../other', 'dependent', 'missing']:
            with self.assertRaisesRegex(ValueError, 'Missing Debian'):
                notices.copyright_for('dependent', {'base': 'notice'}, {'dependent': unresolved})

    def testUnsignedAuditReadsMachOLoadCommandsAndRejectsAdHocSignatures(self):
        import audit
        import struct
        def build(signed):
            commands = struct.pack('<6I', 0x32, 24, 2, 16 << 16, 26 << 16, 0)
            if signed:
                commands += struct.pack('<4I', 0x1d, 16, 0, 0)
            return struct.pack('<8I', 0xfeedfacf, 0x100000c, 0, 2, 1 + int(signed), len(commands), 0, 0) + commands
        self.assertEqual(audit.macho(build(False)), set())
        with self.assertRaisesRegex(ValueError, 'signature'):
            audit.macho(build(True))
        with self.assertRaisesRegex(ValueError, 'Mach-O'):
            audit.macho(b'invalid')

    def testPublicScanRejectsCredentialFragmentsAndUnsafeArchiveNames(self):
        import audit
        for name in ['Payload/../other', 'Payload//x', 'Payload/_CodeSignature/CodeResources',
                     '/absolute', 'Payload/embedded.mobileprovision', 'Payload/.DS_Store', r'Payload\a']:
            with self.assertRaises(ValueError):
                audit.safe_name(name)
        audit.safe_name('Payload/DeepSeekHarness.app/Frameworks/')
        for data in [b'sk-' + b'1' * 32, b'ab' + b'team-private', b'-----BEGIN PRIVATE KEY-----\n' + b'A' * 80]:
            with self.assertRaises(ValueError):
                audit.check_bytes(data, [b'team-private'])

    def testSourceKitContainsOnlyPinnedFilesWithGenericOwnership(self):
        import source_kit
        cache = self.workspace / 'cache'
        cache.mkdir()
        payload = cache / 'upstream.tar.xz'
        payload.write_bytes(b'upstream')
        (cache / 'signing-private.json').write_bytes(b'personal settings')
        record = dict(file='cache/upstream.tar.xz', sha=hashlib.sha256(payload.read_bytes()).hexdigest())
        source_kit.part(self.workspace, self.workspace / 'kit.tar', [record])
        with tarfile.open(self.workspace / 'kit.tar') as tar:
            self.assertEqual(tar.getnames(), ['sources/cache/upstream.tar.xz'])
            item = tar.next() or tar.getmembers()[0]
            self.assertEqual(item.uid, 0)
            self.assertFalse(item.uname)
        payload.write_bytes(b'different')
        with self.assertRaisesRegex(ValueError, 'mismatch'):
            source_kit.part(self.workspace, self.workspace / 'reject.tar', [record])
        self.assertFalse((self.workspace / 'reject.tar').exists())

    def testPublicMatchesAreLimitedToSpecificDiskBlocksAndCounts(self):
        from collections import Counter
        import audit
        pattern = b'sk-' + b'a' * 32
        block = pattern.ljust(4096, b'.')
        approved = Counter({audit.public_match(block, 0): 1})
        with self.assertRaisesRegex(ValueError, 'Credential'):
            audit.check_bytes(block[:-1] + b'x', [], approved)
        audit.check_bytes(block, [], approved)
        with self.assertRaisesRegex(ValueError, 'Credential'):
            audit.check_bytes(block, [], approved)

    def testExecutorNoticesComeFromPinnedArchiveAndRequireEachLicense(self):
        import notices
        archive = self.workspace / 'input.tar'
        with tarfile.open(archive, 'w:') as tar:
            for name, data in [('COPYING', b'license'),
                               ('src/input.c', b'/* Permission is hereby granted, from vendor */\nint value;'),
                               ('unrelated.c', b'/* Permission is hereby granted, from other work */')]:
                info = tarfile.TarInfo('package/' + name)
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
        documents, headers = notices.executor_texts(archive, {'COPYING'}, 'src/')
        self.assertEqual(documents['COPYING'], 'license')
        self.assertIn('from vendor', headers)
        self.assertNotIn('from other work', headers)
        with self.assertRaisesRegex(ValueError, 'Missing executor'):
            notices.executor_texts(archive, {'LICENSE'}, None)

    def testSigningTemplateNeedsNoWorkingTreePackagesLinuxOrEmbedScripts(self):
        import audit
        import plistlib
        xcode = audit.build.project(self.workspace, 'iphoneos', signing_only=True)
        objects = plistlib.loads((xcode / 'project.pbxproj').read_bytes())['objects'].values()
        target = next(o for o in objects if o['isa'] == 'PBXNativeTarget')
        self.assertEqual(target['packageProductDependencies'], [])
        self.assertFalse(any(o['isa'] in ('PBXShellScriptBuildPhase', 'XCLocalSwiftPackageReference') for o in objects))
        self.assertEqual([p.name for p in (self.workspace / 'project/Sources').iterdir()], ['main.swift'])

    def testPersonalSigningRequiresExactArchiveAndSpecificDevelopmentProfile(self):
        import sign
        from datetime import datetime, timedelta
        file = self.workspace / 'changed.ipa'
        file.write_bytes(b'wrong zip')
        with self.assertRaisesRegex(ValueError, 'IPA_HASH'):
            sign.extract(file, '0' * 64, self.workspace)
        ent = {'application-identifier': 'TEAM.com.example.test', 'get-task-allow': True,
               'com.apple.developer.team-identifier': 'TEAM'}
        profile = dict(TeamIdentifier=['TEAM'], DeveloperCertificates=[b'leaf'], ProvisionedDevices=['device'],
                       ExpirationDate=datetime.now() + timedelta(days=2), Entitlements=ent)
        self.assertEqual(sign.validate_identity(profile, ent, b'leaf', 'com.example.test'), 'com.example.test')
        for different, leaf, bundle in [
                ({**ent, 'get-task-allow': False}, b'leaf', 'com.example.test'),
                ({**ent, 'extra': True}, b'leaf', 'com.example.test'),
                (ent, b'unknown', 'com.example.test'), (ent, b'leaf', 'other.bundle')]:
            with self.assertRaises(ValueError):
                sign.validate_identity(profile, different, leaf, bundle)
        with self.assertRaises(ValueError):
            sign.validate_identity(dict(profile, ExpirationDate=datetime(2000, 1, 1)), ent, b'leaf', 'com.example.test')

    def testVirtualScriptsNeverExposeHostBuildPathsInDebuggerNames(self):
        import audit
        audit.check_module(b'//# sourceURL=node_modules/@example/test/index.js')
        for data in [b'//# sourceURL=../../scratch/test/index.js', b'source\n//# sourceURL=/private/build/x.js']:
            with self.assertRaisesRegex(ValueError, 'Debugger'):
                audit.check_module(data)

    def testReleaseChecksumsOnlyCoverAnExplicitCompleteSetWithOneAuditedIPA(self):
        import release_files
        out = self.workspace
        for name in release_files.ASSETS:
            (out / name).write_bytes(b'audited file')
        report = dict(unsigned=True, profileChecked=True, ipaSha256=hashlib.sha256(b'audited file').hexdigest())
        private = out / 'DeepSeekHarness.ipa'
        private.write_text('private')
        with self.assertRaisesRegex(ValueError, 'asset'):
            release_files.checksums(out, report)
        private.unlink()
        with self.assertRaisesRegex(ValueError, 'audit'):
            release_files.checksums(out, dict(report, unsigned=False))
        ipa = out / release_files.IPA
        ipa.write_bytes(b'different')
        with self.assertRaisesRegex(ValueError, 'audit'):
            release_files.checksums(out, report)
        ipa.write_bytes(b'audited file')
        release_files.checksums(out, report)
        rows = (out / 'SHA256SUMS').read_text().splitlines()
        self.assertEqual([line.split('  ')[1] for line in rows], sorted(release_files.ASSETS))
