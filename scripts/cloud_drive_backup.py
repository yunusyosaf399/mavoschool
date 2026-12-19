"""Cloud Run backup job: encrypted archives in private Google Drive.

Only metadata is written back to Firestore. All decrypted temporary files
remain in the job's private ephemeral filesystem. No R2 archive destination.
"""
import configparser
import base64
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from types import SimpleNamespace
import uuid

from production_backup import capture, check_target, digest, run
from scheduled_production_backup import remote_digest, write_evidence

PROJECT = "suffah-high-school"
LOCK_SECONDS = 3 * 3600
ID = re.compile(r"^[A-Za-z0-9_-]{10,200}$")


def config(env):
    if env.get("BACKUP_ENABLED") != "true":
        raise ValueError("Backup job not enabled")
    c = {"bucket": env["BACKUP_EXPORT_BUCKET"], "recipient": env["BACKUP_AGE_RECIPIENT"],
         "r2_source": "school-read:suffah-school-files",
         "drive": "school-drive:", "config": Path(env["BACKUP_RCLONE_CONFIG"])}
    check_target(c["bucket"], c["r2_source"])
    if not re.fullmatch(r"age1[a-z0-9]{50,100}", c["recipient"]):
        raise ValueError("Public age recipient required")
    parser = configparser.ConfigParser(interpolation=None)
    with c["config"].open() as f:
        parser.read_file(f)
    if parser.get("school-read", "type", fallback="") != "s3":
        raise ValueError("R2 read-only source configuration required")
    return c


def configure_connected_drive(c, connection, env, destination):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    if not connection or connection.get("connected") is not True:
        raise ValueError("Connect Google Drive in the owner application")
    folder = connection.get("folderId", "")
    client = env["DRIVE_OAUTH_CLIENT_ID"]
    secret = env["DRIVE_OAUTH_CLIENT_SECRET"]
    if not ID.fullmatch(folder) or connection.get("clientId") != client or not client.endswith(".apps.googleusercontent.com") or not secret:
        raise ValueError("Drive connection requires reauthorization")
    key = base64.b64decode(env["DRIVE_TOKEN_KEY"], validate=True)
    if len(key) != 32:
        raise ValueError("Invalid token encryption key")
    def decode(value):
        return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
    token = AESGCM(key).decrypt(decode(connection["iv"]), decode(connection["cipher"]), b"suffah-drive-refresh-v1").decode("utf-8")
    if not token:
        raise ValueError("Drive refresh token missing")
    parser = configparser.ConfigParser(interpolation=None)
    with c["config"].open() as source:
        parser.read_file(source)
    # Discard any old static Drive credential; always use the owner connection.
    parser["school-drive"] = {"type":"drive", "client_id":client, "client_secret":secret,
        "scope":"drive.file", "root_folder_id":folder,
        "token":json.dumps({"access_token":"","token_type":"Bearer","refresh_token":token,"expiry":"2000-01-01T00:00:00Z"})}
    with destination.open("x") as output:
        os.chmod(destination,0o600)
        parser.write(output)
    c["folderId"] = folder


def drive_id(target, expected_size):
    p = subprocess.run(["rclone", "lsjson", "--stat", target], capture_output=True, check=False)
    if p.returncode:
        raise RuntimeError("Drive file metadata unavailable")
    row = json.loads(p.stdout)
    if not isinstance(row, dict) or row.get("IsDir") or row.get("Size") != expected_size or not ID.fullmatch(row.get("ID", "")):
        raise ValueError("Drive file metadata mismatch")
    return row["ID"]


def publish(c, archive, evidence):
    name = archive.name
    if not re.fullmatch(r"suffah-[0-9]{8}T[0-9]{6}Z-[a-f0-9]{12}\.tar\.age", name):
        raise ValueError("Unexpected archive name")
    expected = evidence["sha256"]
    size = evidence["bytes"]
    if not re.fullmatch(r"[a-f0-9]{64}", expected) or digest(archive) != expected or archive.stat().st_size != size:
        raise ValueError("Local archive mismatch")
    target = c["drive"] + name
    run("rclone", "copyto", str(archive), target, "--immutable")
    if remote_digest(target) != (expected, size):
        raise ValueError("Google Drive archive checksum mismatch")
    file_id = drive_id(target, size)
    receipt = {**evidence, "archive": name, "driveFileId": file_id, "driveFolderId": c["folderId"],
               "driveVerified": True, "verifiedAt": datetime.now(timezone.utc).isoformat(),
               "archiveRecoveryVerified": False, "liveRestorePerformed": False}
    path = archive.with_name(name+".receipt.json")
    write_evidence(path, receipt)
    receipt_target = c["drive"] + path.name
    run("rclone", "copyto", str(path), receipt_target, "--immutable")
    if remote_digest(receipt_target) != (digest(path), path.stat().st_size):
        raise ValueError("Drive receipt checksum mismatch")
    return receipt


def execute():
    from google.cloud import firestore
    os.umask(0o077)
    db = firestore.Client(project=PROJECT)
    ref = db.collection("production_backup_status").document("current")
    drive_ref = db.collection("production_backup_private").document("drive")
    run_id = uuid.uuid4().hex
    now = datetime.now(timezone.utc)

    @firestore.transactional
    def claim(tx):
        row = ref.get(transaction=tx).to_dict() or {}
        connection = drive_ref.get(transaction=tx).to_dict() or {}
        if connection.get("connected") is not True:
            return None
        if row.get("state") == "running" and row.get("leaseUntil") and row["leaseUntil"] > now:
            return False
        tx.set(ref, {"state":"running", "runId":run_id, "startedAt":now,
                     "leaseUntil":now+timedelta(seconds=LOCK_SECONDS), "errorType":""}, merge=True)
        return connection

    connection = claim(db.transaction())
    if not connection:
        print("Backup skipped: no Drive connection or backup already running.")
        return

    @firestore.transactional
    def finish(tx, patch):
        row = ref.get(transaction=tx).to_dict() or {}
        if row.get("runId") != run_id:
            raise RuntimeError("Backup lease lost")
        tx.set(ref, {**patch,"finishedAt":firestore.SERVER_TIMESTAMP,
                     "leaseUntil":datetime.now(timezone.utc)}, merge=True)

    try:
        c = config(os.environ)
        with tempfile.TemporaryDirectory(prefix="suffah-drive-") as temp:
            root = Path(temp)
            work = root/"work"; work.mkdir(mode=0o700)
            output = root/"archive"; output.mkdir(mode=0o700)
            # The mounted secret remains read-only; rclone can refresh its
            # OAuth access token in this private writable copy.
            local_config = root/"rclone.conf"
            configure_connected_drive(c, connection, os.environ, local_config)
            os.environ["RCLONE_CONFIG"] = str(local_config)
            archive = output/("suffah-"+now.strftime("%Y%m%dT%H%M%SZ")+"-"+run_id[:12]+".tar.age")
            result = capture(SimpleNamespace(bucket=c["bucket"], r2_source=c["r2_source"],
                recipient=c["recipient"], output=str(archive), work_dir=str(work),
                confirm="BACK UP SUFFAH PRODUCTION"))
            receipt = publish(c, archive, result)
            finish(db.transaction(), {"state":"verified", "lastVerified":receipt, "errorType":""})
            print(json.dumps({"state":"verified","bytes":receipt["bytes"],"files":receipt["files"],"sha256":receipt["sha256"]}))
    except Exception as exc:
        finish(db.transaction(), {"state":"failed","errorType":type(exc).__name__})
        raise


if __name__ == "__main__":
    try:
        execute()
    except Exception as exc:
        print("Drive backup stopped: "+type(exc).__name__)
        raise SystemExit(1)
