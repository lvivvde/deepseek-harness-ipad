"""App build guards: only verified guest inputs and the prepared web root go into the bundle."""
import importlib.util
import json
import gzip
from pathlib import Path
import plistlib
import subprocess
import tarfile
import tempfile
import zipfile
import unittest

spec = importlib.util.spec_from_file_location('app_build', Path(__file__).with_name('build.py'))
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class PreparedWeb(unittest.TestCase):
    web = build.REPO / 'build/app/Web'

    @unittest.skipUnless((web / 'vfs-image.tar.gz').is_file(), 'run make web to check the packed scripts')
    def testClientModuleScriptsKeepTheirOfficialDebuggerPaths(self):
        with tarfile.open(self.web / 'vfs-image.tar.gz', 'r:gz') as image:
            for package, scripts in [('dsh-client-modules', ('index.js', 'client.js', 'invariant.js')),
                                     ('dsh-client-ui-workspace', ('index.js', 'client.js'))]:
                for script in scripts:
                    name = f'node_modules/@deepseek-ai/{package}/lib/{script}'
                    source = image.extractfile(name).read()
                    self.assertTrue(source.endswith(b'//# sourceURL=' + name.encode()), name)


class Guards(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        root = Path(self.temporary.name)
        self.inputs = root / 'inputs'; self.inputs.mkdir()
        self.manifest = {'files': {}, 'leaseSourceSha256': {}}
        for name in build.FILES:
            (self.inputs / name).write_bytes(('synthetic-' + name).encode())
            self.manifest['files'][name] = build.digest(self.inputs / name)
        for name in ('init.sh', 'agent.cjs'):
            self.manifest['leaseSourceSha256'][name] = build.digest(build.LEASE / name)
        self.stage_guest()
        self.save()
        self.web = root / 'web'; self.web.mkdir()
        files = {}
        for name in ('index.html', 'worker.js', 'connector.js', *build.GIT_SCRIPTS):
            (self.web / name).write_text('synthetic ' + name)
            files[name] = build.digest(self.web / name)
        (self.web / 'web-receipt.json').write_text(json.dumps({'files': files, 'adaptations': build.WEB_ADAPTATIONS}))

    def stage_guest(self, *, extra=None):
        spec = importlib.util.spec_from_file_location("guest", build.REPO / "runtime/build-runtime.py")
        guest = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(guest)
        entries = {"init": (0o100755, (build.LEASE / 'init.sh').read_bytes()),
                   "probe-agent.cjs": (0o100644, (build.LEASE / 'agent.cjs').read_bytes())}
        entries.update(extra or {})
        target = self.inputs / 'initramfs.gz'
        target.write_bytes(guest.make_cpio(entries))
        self.manifest['files'][target.name] = build.digest(target)
        self.save()

    def save(self):
        (self.inputs / 'inputs.json').write_text(json.dumps(self.manifest))

    def testVerifiedInputsAndWebPass(self):
        self.assertEqual(build.validate_inputs(self.inputs)['files'], self.manifest['files'])
        self.assertIn('worker.js', build.validate_web(self.web)['files'])

    def testFirstMacBuildEmbedsNoticesInNewResourcesDirectory(self):
        root = Path(self.temporary.name)
        notices = root / 'notices'
        notices.mkdir()
        (notices / '001.txt').write_text('license')
        resources = 'Demo.app/Contents/Resources'
        subprocess.run(['/bin/bash', '-c', build.EMBED], check=True, cwd=root, env={
            'TARGET_BUILD_DIR': str(root / 'Products'),
            'UNLOCALIZED_RESOURCES_FOLDER_PATH': resources,
            'APP_NOTICES': str(notices), 'APP_WEB': str(self.web),
            'APP_INPUTS': str(self.inputs), 'APP_CPIO': str(self.inputs / 'initramfs.gz'),
        })
        destination = root / 'Products' / resources
        self.assertEqual((destination / 'Notices/001.txt').read_text(), 'license')
        self.assertTrue((destination / 'Web/worker.js').is_file())
        self.assertTrue((destination / 'LinuxInputs/system.raw').is_file())

    def testExtraGuestDiskIsRefused(self):
        self.manifest['files']['user.raw'] = 'untrusted'; self.save()
        with self.assertRaisesRegex(ValueError, 'INPUT_SET_REFUSED'):
            build.validate_inputs(self.inputs)

    def testChangedGuestInputIsRefused(self):
        (self.inputs / 'system.raw').write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'INPUT_HASH_MISMATCH'):
            build.validate_inputs(self.inputs)

    def testPreparedGuestMustMatchCommittedAgent(self):
        self.manifest['leaseSourceSha256']['agent.cjs'] = 'changed'; self.save()
        with self.assertRaisesRegex(ValueError, 'GUEST_SOURCE_CHANGED'):
            build.validate_inputs(self.inputs)

    def testGuestCannotShipStaticBootCredentials(self):
        path = self.inputs / 'token-private'
        path.write_text('synthetic-token-for-testing')
        with self.assertRaisesRegex(ValueError, 'STATIC_TOKEN_REFUSED'):
            build.validate_inputs(self.inputs)
        path.unlink()
        self.stage_guest(extra={'probe-token': (0o100600, b'synthetic')})
        with self.assertRaisesRegex(ValueError, 'STATIC_TOKEN_REFUSED'):
            build.validate_inputs(self.inputs)

    def testGuestChecksActualAgentBytesNotJustReceipt(self):
        self.stage_guest(extra={'probe-agent.cjs': (0o100755, b'old agent')})
        with self.assertRaisesRegex(ValueError, 'GUEST_SOURCE_CHANGED'):
            build.validate_inputs(self.inputs)

    def testPackagedLinuxUsesOnlyTheValidatedCpioWithoutGuestDecompression(self):
        self.assertEqual(build.validate_initramfs(self.inputs / 'initramfs.gz'),
                         gzip.decompress((self.inputs / 'initramfs.gz').read_bytes()))
        self.assertIn('initramfs.cpio', build.EMBED)
        self.assertNotIn('initramfs.gz', build.EMBED)

    def testGuestForbidsSecondUnreviewedInitramfs(self):
        image = self.inputs / 'initramfs.gz'
        image.write_bytes(image.read_bytes() + gzip.compress(b"another segment"))
        self.manifest['files'][image.name] = build.digest(image)
        self.save()
        with self.assertRaisesRegex(ValueError, 'INITRAMFS_REFUSED'):
            build.validate_inputs(self.inputs)

    def testChangedWebFileIsRefused(self):
        (self.web / 'worker.js').write_text('changed')
        with self.assertRaisesRegex(ValueError, 'WEB_HASH_MISMATCH'):
            build.validate_web(self.web)

    def testWebMustDeclareExactlyTheReviewedAdaptations(self):
        path = self.web / 'web-receipt.json'
        receipt = json.loads(path.read_text())
        reviewed = receipt.pop('adaptations')
        path.write_text(json.dumps(receipt))
        with self.assertRaisesRegex(ValueError, 'WEB_ADAPTATIONS_REFUSED'):
            build.validate_web(self.web)
        self.assertIn('native-client-script-utf8', reviewed)
        self.assertIn('workspace-startup-selection', reviewed)
        self.assertEqual(len(reviewed), len(set(reviewed)))
        for changed in (reviewed[:-1], reviewed + ['unknown'], reviewed + reviewed[:1], list(reversed(reviewed))):
            with self.subTest(adaptations=changed):
                path.write_text(json.dumps({**receipt, 'adaptations': changed}))
                with self.assertRaisesRegex(ValueError, 'WEB_ADAPTATIONS_REFUSED'):
                    build.validate_web(self.web)

    def testWebWithoutTheBridgeIsRefused(self):
        receipt = json.loads((self.web / 'web-receipt.json').read_text())
        del receipt['files']['connector.js']
        (self.web / 'web-receipt.json').write_text(json.dumps(receipt))
        with self.assertRaisesRegex(ValueError, 'WEB_SET_REFUSED'):
            build.validate_web(self.web)

    def testOutputCannotRemoveBuildRootOrInputs(self):
        root = build.REPO / 'build'
        with self.assertRaisesRegex(ValueError, 'OUTPUT_MUST_BE_IN_IGNORED_BUILD'):
            build.check_output(root)
        with self.assertRaisesRegex(ValueError, 'OUTPUT_OVERLAPS_INPUT'):
            build.check_output(root / 'test', [root / 'test' / 'web'])
        with self.assertRaisesRegex(ValueError, 'OUTPUT_OVERLAPS_INPUT'):
            build.check_output(root / 'test' / 'web' / 'generated', [root / 'test' / 'web'])
        build.check_output(root / 'test' / 'generated', [root / 'test' / 'web', None])

    def testOutputOutsideIgnoredBuildIsRefused(self):
        with self.assertRaisesRegex(ValueError, 'OUTPUT_MUST_BE_IN_IGNORED_BUILD'):
            build.check_output(Path(self.temporary.name) / 'app')

    def testGeneratedProjectIsTheSeparateUnsignedMacApp(self):
        xcode = build.project(Path(self.temporary.name) / 'out', 'macosx')
        project = plistlib.loads((xcode / 'project.pbxproj').read_bytes())
        objects = project['objects'].values()
        settings = next(o['buildSettings'] for o in objects if o['isa'] == 'XCBuildConfiguration')
        self.assertEqual(settings['PRODUCT_BUNDLE_IDENTIFIER'], 'org.lvivvde.harness.candidate')
        self.assertEqual(settings['SDKROOT'], 'macosx')
        self.assertEqual(sorted(o['productName'] for o in objects if o['isa'] == 'XCSwiftPackageProductDependency'),
                         ['HarnessCore', 'ModelGateway'])
        sources = sorted(p.name for p in (xcode.parent / 'Sources').iterdir())
        self.assertEqual(sources, sorted(p.name for p in build.APP_SOURCES.glob('*.swift')))

        info = plistlib.loads((xcode.parent / 'Info.plist').read_bytes())
        self.assertEqual(info['NSPrincipalClass'], 'NSApplication')

    def testFilesCanRecognizeWorkspaceBackupsWithoutOpeningThemAutomatically(self):
        xcode = build.project(Path(self.temporary.name) / 'out', 'iphoneos')
        info = plistlib.loads((xcode.parent / 'Info.plist').read_bytes())
        types = [entry for entry in info.get('UTExportedTypeDeclarations', [])
                 if 'dshbackup' in entry['UTTypeTagSpecification'].get('public.filename-extension', [])]
        self.assertEqual(len(types), 1)
        self.assertEqual(types[0]['UTTypeIdentifier'], 'org.lvivvde.harness.project-backup')
        self.assertIn('public.data', types[0]['UTTypeConformsTo'])
        self.assertNotIn('CFBundleDocumentTypes', info)

    def testGeneratedIPadProjectEmbedsTheExecutor(self):
        xcode = build.project(Path(self.temporary.name) / 'out', 'iphoneos')
        objects = plistlib.loads((xcode / 'project.pbxproj').read_bytes())['objects'].values()
        settings = next(o['buildSettings'] for o in objects if o['isa'] == 'XCBuildConfiguration')
        self.assertEqual(settings['PRODUCT_BUNDLE_IDENTIFIER'], 'org.lvivvde.harness.candidate')
        self.assertEqual((settings['SDKROOT'], settings['TARGETED_DEVICE_FAMILY']), ('iphoneos', '2'))
        self.assertIn('@executable_path/Frameworks', settings['LD_RUNPATH_SEARCH_PATHS'])
        info = plistlib.loads((xcode.parent / 'Info.plist').read_bytes())
        self.assertTrue(info['LSRequiresIPhoneOS'])
        self.assertNotIn('NSPrincipalClass', info)
        script = next(o['shellScript'] for o in objects if o['isa'] == 'PBXShellScriptBuildPhase')
        self.assertIn('APP_EXECUTOR', script)

    def executor(self, names=('qemu-aarch64-softmmu.framework', 'slirp.0.framework')):
        executor = Path(self.temporary.name) / 'executor'
        records = []
        for name in names:
            folder = executor / 'Frameworks' / name; folder.mkdir(parents=True)
            binary = folder / name.removesuffix('.framework'); binary.write_bytes(name.encode())
            records.append({'framework': name, 'sha256': build.digest(binary)})
        (executor / 'frameworks.json').write_text(json.dumps({'frameworks': records}))
        return executor

    def testVerifiedExecutorPasses(self):
        self.assertEqual(len(build.validate_executor(self.executor())), 2)

    def testExecutorWithoutQemuIsRefused(self):
        with self.assertRaisesRegex(ValueError, 'EXECUTOR_CLOSURE_REFUSED'):
            build.validate_executor(self.executor(('slirp.0.framework',)))

    def testExecutorWithAnUnlistedFrameworkIsRefused(self):
        executor = self.executor()
        (executor / 'Frameworks/extra.framework').mkdir()
        with self.assertRaisesRegex(ValueError, 'EXECUTOR_CLOSURE_REFUSED'):
            build.validate_executor(executor)

    def testChangedExecutorIsRefused(self):
        executor = self.executor()
        (executor / 'Frameworks/slirp.0.framework/slirp.0').write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'EXECUTOR_HASH_MISMATCH'):
            build.validate_executor(executor)

    def testNoticeManifestCannotOmitAlterOrAddMaterial(self):
        notices = Path(self.temporary.name) / 'Notices'
        notices.mkdir()
        license_file = notices / '001.txt'
        license_file.write_text('An upstream license')
        record = dict(title='Upstream', group='App', file='001.txt', sha256=build.digest(license_file))
        index = notices / 'index.json'
        index.write_text(json.dumps([record]))
        self.assertEqual(build.validate_notices(notices), build.digest(index))
        license_file.write_text('changed')
        with self.assertRaisesRegex(ValueError, 'NOTICES_REFUSED'):
            build.validate_notices(notices)
        index.write_text('[]')
        with self.assertRaisesRegex(ValueError, 'NOTICES_REFUSED'):
            build.validate_notices(notices)

    def testIPadIconCatalogIsCompiledIntoTheApp(self):
        xcode = build.project(Path(self.temporary.name) / 'out', 'iphoneos')
        objects = plistlib.loads((xcode / 'project.pbxproj').read_bytes())['objects'].values()
        settings = next(o['buildSettings'] for o in objects if o['isa'] == 'XCBuildConfiguration')
        self.assertEqual(settings['ASSETCATALOG_COMPILER_APPICON_NAME'], 'AppIcon')
        self.assertTrue(any(o['isa'] == 'PBXResourcesBuildPhase' and o['files'] for o in objects))
        icons = json.loads((xcode.parent / 'Assets.xcassets/AppIcon.appiconset/Contents.json').read_text())
        self.assertIn('1024x1024', {i['size'] for i in icons['images']})

    def testPublicIPAKeepsPayloadExecutablesAndEmptyFirmwareFolderOnly(self):
        root = Path(self.temporary.name)
        app = root / (build.NAME + '.app')
        (app / 'qemu').mkdir(parents=True)
        binary = app / build.NAME
        binary.write_bytes(b'synthetic')
        binary.chmod(0o755)
        out = root / 'unsigned.ipa'
        build.package_unsigned(app, out)
        with zipfile.ZipFile(out) as archive:
            base = 'Payload/DeepSeekHarness.app/'
            self.assertIn(base + 'qemu/', archive.namelist())
            self.assertTrue(archive.getinfo(base + build.NAME).external_attr >> 16 & 0o111)
            self.assertTrue(all(n.startswith(base) for n in archive.namelist()))

    def testPublicPackageRejectsProvisioningSignaturesHiddenFilesAndLinks(self):
        root = Path(self.temporary.name)
        app = root / (build.NAME + '.app')
        app.mkdir()
        for name in ('embedded.mobileprovision', '_CodeSignature', '.DS_Store', 'token-private', 'user.raw', 'identity.p12'):
            path = app / name
            path.touch()
            with self.assertRaisesRegex(ValueError, 'PUBLIC_PAYLOAD_REFUSED'):
                build.package_unsigned(app, root / 'refused.ipa')
            path.unlink()
        (app / 'external').symlink_to(self.web)
        with self.assertRaisesRegex(ValueError, 'PUBLIC_PAYLOAD_REFUSED'):
            build.package_unsigned(app, root / 'refused.ipa')
        self.assertFalse((root / 'refused.ipa').exists())

    def testSigningSettingsAreLimitedToTheTeamProfileAndBundleId(self):
        path = Path(self.temporary.name) / 'signing.json'
        path.write_text(json.dumps({'DEVELOPMENT_TEAM': 'TEAM'}))
        self.assertEqual(build.signing_settings(path), ['DEVELOPMENT_TEAM=TEAM'])
        path.write_text(json.dumps({'DEVELOPMENT_TEAM': 'TEAM', 'PRODUCT_BUNDLE_IDENTIFIER': 'com.example.harness'}))
        self.assertEqual(build.signing_settings(path),
                         ['DEVELOPMENT_TEAM=TEAM', 'PRODUCT_BUNDLE_IDENTIFIER=com.example.harness'])
        for refused in ({'DEVELOPMENT_TEAM': 'TEAM', 'OTHER_LDFLAGS': '-x'},
                        {'DEVELOPMENT_TEAM': 'TEAM', 'PRODUCT_BUNDLE_IDENTIFIER': 'harness'},
                        {'DEVELOPMENT_TEAM': 'TEAM', 'PRODUCT_BUNDLE_IDENTIFIER': 'com.example.$(X)'}):
            path.write_text(json.dumps(refused))
            with self.assertRaisesRegex(ValueError, 'SIGNING_SETTINGS_REFUSED'):
                build.signing_settings(path)


if __name__ == '__main__':
    unittest.main()
