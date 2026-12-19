import json
from pathlib import Path
import tempfile
import unittest
from production_backup import manifest, verify, check_target

class BackupTests(unittest.TestCase):
    def fixture(self, root):
        for name in ("firestore","auth","r2"):
            (root/name).mkdir()
        (root/"firestore/test.overall_export_metadata").write_bytes(b"fixture")
        (root/"auth/users.json").write_text('{"users":[]}')
        (root/"r2/photo.webp").write_bytes(b"fixture")
        (root/"manifest.json").write_text(json.dumps(manifest(root,"test")))
    def test_integrity(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            self.fixture(root)
            self.assertEqual(verify(root),3)
            (root/"r2/photo.webp").write_bytes(b"changed")
            with self.assertRaises(ValueError):
                verify(root)
    def test_missing_and_extra(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            self.fixture(root)
            (root/"r2/extra").write_bytes(b"extra")
            with self.assertRaises(ValueError):
                verify(root)
    def test_explicit_targets(self):
        check_target("gs://suffah-backup-private","r2:school-files")
        for bucket,remote in [("gs://bucket/prefix","r2:school-files"),("gs://bucket","r2:")]:
            with self.assertRaises(ValueError):
                check_target(bucket,remote)
