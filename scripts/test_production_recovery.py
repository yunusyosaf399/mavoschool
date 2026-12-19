import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from production_backup import manifest,digest,verify
from verify_production_archive import extract_verified,verify_archive
from backup_recovery_checks import staging_project
from staging_recovery import auth_identity,prepare,compare_staging
from scheduled_production_backup import replicate,configuration,scheduled


class RecoveryTests(unittest.TestCase):
    def fixture(self,root):
        for name in ("firestore","auth","r2"):
            (root/name).mkdir()
        (root/"firestore/test.overall_export_metadata").write_bytes(b"synthetic export")
        (root/"firestore/reconciliation.json").write_text('{"students":{"count":1}}')
        (root/"auth/users.json").write_text('{"users":[{"localId":"synthetic-id","email":"fixture@example.invalid","passwordHash":"fixture"}]}')
        (root/"r2/photo.webp").write_bytes(b"synthetic file")
        (root/"manifest.json").write_text(json.dumps(manifest(root,"fixture")))
    def archive(self,root):
        data=io.BytesIO()
        with tarfile.open(fileobj=data,mode="w") as tar:
            for p in sorted(root.iterdir()):
                tar.add(p,arcname=p.name)
        data.seek(0)
        return data
    def test_safe_extract_and_prepare(self):
        with tempfile.TemporaryDirectory() as temp:
            base=Path(temp);src=base/"source";src.mkdir()
            self.fixture(src)
            dest=base/"verified";dest.mkdir()
            self.assertEqual(extract_verified(self.archive(src),dest),4)
            restored=base/"stage"
            self.assertTrue(prepare(dest,restored)["preparedForStaging"])
            self.assertEqual(verify(restored),4)
            with self.assertRaises(FileExistsError):
                prepare(dest,restored)
    def test_reject_unsafe_paths_links_and_duplicates(self):
        for name,kind in [("../escape",tarfile.REGTYPE),("/absolute",tarfile.REGTYPE),
                         ("r2/../escape",tarfile.REGTYPE),("r2/evil",tarfile.SYMTYPE),
                         ("r2/evil",tarfile.LNKTYPE),("r2/evil",tarfile.FIFOTYPE),
                         ("r2\\evil",tarfile.REGTYPE),("r2/C:evil",tarfile.REGTYPE)]:
            with self.subTest(name=name,kind=kind),tempfile.TemporaryDirectory() as temp:
                stream=io.BytesIO()
                with tarfile.open(fileobj=stream,mode="w") as tar:
                    info=tarfile.TarInfo(name);info.type=kind;info.linkname="../outside"
                    tar.addfile(info,io.BytesIO(b"") if kind==tarfile.REGTYPE else None)
                stream.seek(0)
                with self.assertRaises(ValueError):
                    extract_verified(stream,temp)
        with tempfile.TemporaryDirectory() as temp:
            stream=io.BytesIO()
            with tarfile.open(fileobj=stream,mode="w") as tar:
                for _ in range(2):
                    tar.addfile(tarfile.TarInfo("r2/repeated"),io.BytesIO(b""))
            stream.seek(0)
            with self.assertRaises(ValueError):
                extract_verified(stream,temp)
    def test_tamper_limits_and_unexpected_root(self):
        with tempfile.TemporaryDirectory() as temp:
            base=Path(temp);src=base/"src";src.mkdir();self.fixture(src)
            (src/"r2/photo.webp").write_bytes(b"tampered")
            dst=base/"dst";dst.mkdir()
            with self.assertRaises(ValueError):extract_verified(self.archive(src),dst)
            dst2=base/"dst2";dst2.mkdir()
            with self.assertRaises(ValueError):extract_verified(self.archive(src),dst2,max_bytes=1)
            (src/"unexpected").touch()
            with self.assertRaises(ValueError):verify(src)
    @unittest.skipUnless(shutil.which("age") and shutil.which("age-keygen"),"age binaries unavailable")
    def test_real_encryption_and_authentication(self):
        with tempfile.TemporaryDirectory() as temp:
            base=Path(temp);src=base/"src";src.mkdir();self.fixture(src)
            key=base/"identity.txt"
            subprocess.run(["age-keygen","-o",str(key)],check=True,capture_output=True)
            recipient=subprocess.check_output(["age-keygen","-y",str(key)],text=True).strip()
            encrypted=base/"backup.age"
            with encrypted.open("wb") as output:
                subprocess.run(["age","-r",recipient],input=self.archive(src).getvalue(),stdout=output,check=True)
            result=verify_archive(encrypted,key,digest(encrypted),base)
            self.assertEqual(result["files"],4)
            self.assertEqual(result["authUsers"],1)
            self.assertFalse(result["liveRestorePerformed"])
            original=digest(encrypted)
            contents=encrypted.read_bytes()
            encrypted.write_bytes(contents[:-1]+bytes([contents[-1]^1]))
            with self.assertRaises(ValueError):verify_archive(encrypted,key,original,base)
            with self.assertRaises((ValueError,tarfile.TarError,EOFError)):verify_archive(encrypted,key,digest(encrypted),base)
            self.assertEqual(list(base.glob("suffah-rehearsal-*")),[])
    def test_staging_guards_and_identity_checks(self):
        for target in ("suffah-high-school","production","suffah-restore-","suffah-restore-../x"):
            with self.assertRaises(ValueError):staging_project(target)
        self.assertEqual(staging_project("suffah-restore-drill"),"suffah-restore-drill")
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);self.fixture(root)
            with patch("staging_recovery.controls",return_value={"students":{"count":1}}):
                with self.assertRaises(ValueError):compare_staging(root,"suffah-high-school","r2:suffah-restore-drill","school-files","VERIFY ISOLATED STAGING")
                with self.assertRaises(ValueError):compare_staging(root,"suffah-restore-drill","r2:school-files","school-files","VERIFY ISOLATED STAGING")
                def fake_run(*args):
                    if args[0]=="firebase":
                        shutil.copyfile(root/"auth/users.json",args[2])
                with patch("staging_recovery.run",side_effect=fake_run) as run:
                    result=compare_staging(root,"suffah-restore-drill","r2:suffah-restore-drill","school-files","VERIFY ISOLATED STAGING")
                    self.assertTrue(result["r2ContentsMatched"])
                    self.assertFalse(result["passwordLoginVerified"])
                    self.assertEqual(run.call_count,2)
            with patch("staging_recovery.controls",return_value={"students":{"count":2}}):
                with self.assertRaises(ValueError):compare_staging(root,"suffah-restore-drill","r2:suffah-restore-drill","school-files","VERIFY ISOLATED STAGING")
    def test_independent_copy_is_verified_not_just_uploaded(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            name="suffah-20261213T000000Z-abcdef123456.tar.age";p=root/name;p.write_bytes(b"ciphertext")
            c={"output_dir":root,"archive_remote":"archive:private-drill"}
            e={"archive":name,"sha256":digest(p),"bytes":p.stat().st_size}
            with patch("scheduled_production_backup.run"),patch("scheduled_production_backup.remote_digest",return_value=("0"*64,1)):
                with self.assertRaises(ValueError):replicate(c,e)
                self.assertFalse((root/(name+".receipt.json")).exists())
            with patch("scheduled_production_backup.run") as run,patch("scheduled_production_backup.remote_digest",return_value=(digest(p),p.stat().st_size)):
                self.assertTrue(replicate(c,e)["independentCopyVerified"])
                self.assertIn("--immutable",run.call_args.args)
                self.assertFalse(json.loads((root/(name+".receipt.json")).read_text())["archiveRecoveryVerified"])
    def test_config_and_scheduled_failure(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);out=root/"out";out.mkdir(mode=0o700);work=root/"work";work.mkdir(mode=0o700)
            config=root/"config.json"
            raw={"enabled":True,"confirm":"BACK UP SUFFAH PRODUCTION","bucket":"gs://private-exports","r2_source":"read:school-files","archive_remote":"write:private-archives","recipient":"age1"+"a"*60,"output_dir":str(out),"work_dir":str(work)}
            config.write_text(json.dumps(raw));os.chmod(config,0o600)
            c=configuration(config)
            with patch("scheduled_production_backup.capture",side_effect=RuntimeError("fixture")):
                with self.assertRaises(RuntimeError):scheduled(c)
            self.assertEqual(json.loads((out/"latest-status.json").read_text())["state"],"failed")
            config.write_text(json.dumps({**raw,"archive_remote":"another:school-files"}))
            with self.assertRaises(ValueError):configuration(config)
            config.write_text(json.dumps({**raw,"enabled":False}))
            with self.assertRaises(ValueError):configuration(config)
