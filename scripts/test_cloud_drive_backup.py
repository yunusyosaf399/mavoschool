import json
import base64
import configparser
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from cloud_drive_backup import config, publish, drive_id, configure_connected_drive
from production_backup import digest


class DriveBackupTests(unittest.TestCase):
    def setup_config(self, root):
        path = root/"rclone.conf"
        path.write_text("[school-read]\ntype = s3\n[school-drive]\ntype = drive\nroot_folder_id = folderABC12345\n")
        return {"BACKUP_ENABLED":"true","BACKUP_EXPORT_BUCKET":"gs://private-staging",
                "BACKUP_AGE_RECIPIENT":"age1"+"a"*60,"BACKUP_RCLONE_CONFIG":str(path)}

    def test_config_requires_fixed_private_drive_folder(self):
        with tempfile.TemporaryDirectory() as temp:
            env=self.setup_config(Path(temp))
            c=config(env)
            self.assertEqual(c["drive"],"school-drive:")
            self.assertEqual(c["r2_source"],"school-read:suffah-school-files")
            self.assertNotIn("folderId",c)
            with self.assertRaises(ValueError):config({**env,"BACKUP_ENABLED":"false"})
            Path(env["BACKUP_RCLONE_CONFIG"]).write_text("[school-drive]\ntype = s3\nroot_folder_id = folderABC12345\n")
            with self.assertRaises(ValueError):config(env)

    def test_archive_and_receipt_verified_before_publish(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);c=config(self.setup_config(root));c["folderId"]="folderABC12345"
            archive=root/"suffah-20261213T000000Z-abcdef123456.tar.age"
            archive.write_bytes(b"synthetic ciphertext")
            evidence={"sha256":digest(archive),"bytes":archive.stat().st_size,"files":3}
            def downloaded(target):
                path=root/target.split(":",1)[1]
                return digest(path),path.stat().st_size
            with patch("cloud_drive_backup.run") as run,patch("cloud_drive_backup.remote_digest",side_effect=downloaded),patch("cloud_drive_backup.drive_id",return_value="privateFile12345"):
                receipt=publish(c,archive,evidence)
            self.assertTrue(receipt["driveVerified"])
            self.assertFalse(receipt["archiveRecoveryVerified"])
            self.assertEqual(receipt["driveFileId"],"privateFile12345")
            self.assertEqual(run.call_count,2)
            self.assertTrue(all("--immutable" in x.args for x in run.call_args_list))
            self.assertEqual(json.loads(archive.with_name(archive.name+".receipt.json").read_text()),receipt)

    def test_checksum_failure_never_returns_verified_receipt(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);c=config(self.setup_config(root))
            archive=root/"suffah-20261213T000000Z-abcdef123456.tar.age";archive.write_bytes(b"ciphertext")
            evidence={"sha256":digest(archive),"bytes":archive.stat().st_size,"files":3}
            with patch("cloud_drive_backup.run"),patch("cloud_drive_backup.remote_digest",return_value=("0"*64,10)):
                with self.assertRaises(ValueError):publish(c,archive,evidence)
            self.assertFalse(archive.with_name(archive.name+".receipt.json").exists())

    def test_drive_metadata_must_match_archive_size_and_id(self):
        from types import SimpleNamespace
        for row in ({"ID":"privateFile12345","Size":2,"IsDir":True},{"ID":"bad","Size":2},{"ID":"privateFile12345","Size":5}):
            with patch("cloud_drive_backup.subprocess.run",return_value=SimpleNamespace(returncode=0,stdout=json.dumps(row).encode())):
                with self.assertRaises(ValueError):drive_id("school-drive:file",2)
        with patch("cloud_drive_backup.subprocess.run",return_value=SimpleNamespace(returncode=0,stdout=b'{"ID":"privateFile12345","Size":2,"IsDir":false}')):
            self.assertEqual(drive_id("school-drive:file",2),"privateFile12345")

    def test_dynamic_owner_connection_decrypts_and_replaces_static_drive(self):
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); env=self.setup_config(root); c=config(env)
            key=b"k"*32; iv=b"i"*12
            b64=lambda b:base64.urlsafe_b64encode(b).decode().rstrip("=")
            env.update(DRIVE_TOKEN_KEY=base64.b64encode(key).decode(),DRIVE_OAUTH_CLIENT_ID="test.apps.googleusercontent.com",DRIVE_OAUTH_CLIENT_SECRET="fixture-secret")
            connection={"connected":True,"folderId":"newFolder12345","clientId":env["DRIVE_OAUTH_CLIENT_ID"],"iv":b64(iv),
                "cipher":b64(AESGCM(key).encrypt(iv,b"fixture-refresh-token",b"suffah-drive-refresh-v1"))}
            dest=root/"runtime.conf"
            configure_connected_drive(c,connection,env,dest)
            parser=configparser.ConfigParser(interpolation=None);parser.read(dest)
            self.assertEqual(parser["school-drive"]["scope"],"drive.file")
            self.assertEqual(parser["school-drive"]["root_folder_id"],"newFolder12345")
            self.assertEqual(json.loads(parser["school-drive"]["token"])["refresh_token"],"fixture-refresh-token")
            self.assertEqual(c["folderId"],"newFolder12345")
            with self.assertRaises(ValueError):configure_connected_drive(c,None,env,root/"none.conf")
            with self.assertRaises(ValueError):configure_connected_drive(c,{**connection,"clientId":"other"},env,root/"wrong.conf")
