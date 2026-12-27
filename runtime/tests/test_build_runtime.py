import hashlib
import json
import os
from pathlib import Path
import runpy
import stat
import subprocess
import sys
import tempfile
import unittest

BUILDER = Path(__file__).resolve().parents[1] / 'build-runtime.py'

class RuntimeBuildTests(unittest.TestCase):
    def test_read_only_tools_remain_traversable_when_built_with_private_umask(self):
        # Stripping the Node archive's top directory leaves opt/node implicit.
        entries = {
            'opt': (stat.S_IFDIR | 0o755, b''),
            'opt/node/bin': (stat.S_IFDIR | 0o755, b''),
            'opt/node/bin/node': (stat.S_IFREG | 0o755, b'node'),
            'opt/pnpm/bin/pnpm.mjs': (stat.S_IFREG | 0o644, b'pnpm'),
            'usr/local/bin': (stat.S_IFDIR | 0o755, b''),
            'opt/private': (stat.S_IFDIR | 0o700, b''),
        }
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            original = os.umask(0o077)
            try:
                runpy.run_path(str(BUILDER))['write_tree'](entries, root)
            finally:
                os.umask(original)
            for name in ('opt/node', 'opt/pnpm', 'opt/pnpm/bin', 'usr/local'):
                with self.subTest(name=name):
                    self.assertEqual(stat.S_IMODE((root / name).stat().st_mode), 0o755)
            self.assertEqual(stat.S_IMODE((root / 'opt/private').stat().st_mode), 0o700)

    def test_read_only_image_shares_equal_node_headers_without_changing_other_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            regular = stat.S_IFREG | 0o644
            base = 'opt/node/include/node/openssl/archs/'
            first, duplicate = base + 'a/one.h', base + 'b/two.h'
            entries = {
                first: (regular, b'header'),
                duplicate: (regular, b'header'),
                base + 'b/private.h': (stat.S_IFREG | 0o600, b'header'),
                base + 'c/one.h': (regular, b'different'),
                base + 'b/notes.txt': (regular, b'header'),
                'usr/include/one.h': (regular, b'header'),
                'usr/include/alias.h': ('hardlink', duplicate),
                base + 'b/link.h': (stat.S_IFLNK | 0o777, b'two.h'),
            }
            runpy.run_path(str(BUILDER))['write_tree'](entries, root)
            self.assertTrue((root / first).samefile(root / duplicate))
            self.assertTrue((root / 'usr/include/alias.h').samefile(root / duplicate))
            self.assertEqual((root / (base + 'b/link.h')).readlink(), Path('two.h'))
            for name, (mode, payload) in entries.items():
                if mode == 'hardlink' or not stat.S_ISREG(mode):
                    continue
                path = root / name
                self.assertEqual(path.read_bytes(), payload)
                self.assertEqual(stat.S_IMODE(path.stat().st_mode), stat.S_IMODE(mode))
                if name not in (first, duplicate):
                    self.assertFalse(path.samefile(root / first))

    def test_corrupt_locked_input_is_rejected_before_building(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'Image').write_bytes(b'corrupted kernel')
            lock = root / 'lock.json'
            lock.write_text(json.dumps({'inputs': [{'file': 'Image', 'sha256': hashlib.sha256(b'known kernel').hexdigest()}]}))
            result = subprocess.run([sys.executable, str(BUILDER), '--inputs', str(root), '--lock', str(lock), '--verify-inputs'], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Input digest mismatch: Image', result.stderr)

    def test_build_never_replaces_an_existing_output_or_user_seed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            lock = root / 'lock.json'
            lock.write_text(json.dumps({'inputs': []}))
            output = root / 'Guest'
            output.mkdir()
            seed = output / 'user-seed.raw'
            seed.write_bytes(b'preserve this disk')
            result = subprocess.run([sys.executable, str(BUILDER), '--inputs', str(root), '--lock', str(lock), '--output', str(output)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Output already exists', result.stderr)
            self.assertEqual(seed.read_bytes(), b'preserve this disk')

    def test_worker_guest_rejects_unpinned_pnpm_before_disk_creation(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            pnpm = root / 'pnpm.tgz'
            pnpm.write_bytes(b'untrusted')
            baseline = json.loads((BUILDER.parent / 'inputs.lock.json').read_text())
            baseline['inputs'] = []
            lock = root / 'lock.json'
            lock.write_text(json.dumps(baseline))
            result = subprocess.run([sys.executable, str(BUILDER), '--inputs', str(root), '--lock', str(lock),
                                     '--output', str(root / 'system'), '--pnpm-archive', str(pnpm),
                                     '--mke2fs', 'false', '--unsquashfs', 'false'], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('pnpm integrity mismatch', result.stderr)
            self.assertFalse((root / 'system').exists())


if __name__ == '__main__':
    unittest.main()
