#!/usr/bin/env python3
"""Operator-only encrypted production backup. No live restore or deletion."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import uuid
from datetime import datetime, timezone
from backup_recovery_checks import controls

PROJECT = "suffah-high-school"
SECTIONS = ("firestore", "auth", "r2")

def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def inventory(root):
    root = Path(root)
    result = {}
    for section in SECTIONS:
        folder = root / section
        if not folder.is_dir() or folder.is_symlink():
            raise ValueError("Missing or unsafe backup section")
        for path in sorted(folder.rglob("*")):
            if any("\\" in part or ":" in part for part in path.relative_to(root).parts):
                raise ValueError("Unsupported backup filename")
            if path.is_symlink() or not (path.is_dir() or path.is_file()):
                raise ValueError("Unsupported backup entry")
            if path.is_file():
                result[path.relative_to(root).as_posix()] = {
                    "bytes": path.stat().st_size, "sha256": digest(path)}
    if not any(k.startswith("firestore/") and k.endswith(".overall_export_metadata") for k in result):
        raise ValueError("Missing Firestore export metadata")
    if "auth/users.json" not in result:
        raise ValueError("Missing Auth export")
    auth = json.loads((root / "auth/users.json").read_text(encoding="utf-8"))
    if not isinstance(auth.get("users"), list):
        raise ValueError("Invalid Auth export")
    return result

def manifest(root, stamp):
    return {"version": 1, "sourceProject": PROJECT, "createdAt": stamp,
            "atomicAcrossServices": False, "files": inventory(root)}

def verify(root):
    root = Path(root)
    manifest_path = root / "manifest.json"
    if root.is_symlink() or manifest_path.is_symlink() or not manifest_path.is_file():
        raise ValueError("Unsafe backup manifest")
    if {p.name for p in root.iterdir()} != set(SECTIONS) | {"manifest.json"}:
        raise ValueError("Unexpected backup root entries")
    expected = json.loads(manifest_path.read_text(encoding="utf-8"))
    if expected.get("version") != 1 or expected.get("sourceProject") != PROJECT:
        raise ValueError("Unsupported backup manifest")
    if expected.get("files") != inventory(root):
        raise ValueError("Backup integrity verification failed")
    return len(expected["files"])

def run(*args):
    # Never echo command output, account records, object names or credentials.
    completed = subprocess.run(args, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, check=False)
    if completed.returncode:
        raise RuntimeError(f"{args[0]} failed (exit {completed.returncode})")

def check_target(bucket, remote):
    if not re.fullmatch(r"gs://[a-z0-9][a-z0-9._-]{2,221}", bucket):
        raise ValueError("Use a dedicated gs:// backup bucket without a path")
    if not re.fullmatch(r"[A-Za-z0-9_-]+:[A-Za-z0-9][A-Za-z0-9._-]+", remote):
        raise ValueError("Use an explicitly configured read-only rclone R2 bucket remote")

def capture(args):
    check_target(args.bucket, args.r2_source)
    if args.confirm != "BACK UP SUFFAH PRODUCTION":
        raise ValueError("Explicit production backup confirmation required")
    if not args.recipient.startswith("age1"):
        raise ValueError("Supply an age public recipient, not a private key")
    output = Path(args.output).resolve()
    if output.suffix != ".age" or output.exists():
        raise ValueError("Output must be a new .age file")
    work = Path(args.work_dir).resolve()
    if output.is_relative_to(work):
        raise ValueError("Keep encrypted output outside temporary work")
    if not work.is_dir():
        raise ValueError("Use an existing encrypted private work directory")
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "-" + uuid.uuid4().hex[:12]
    prefix = f"{args.bucket}/suffah-backup-{stamp}"
    with tempfile.TemporaryDirectory(prefix="suffah-backup-", dir=work) as folder:
        root = Path(folder)
        for part in SECTIONS:
            (root / part).mkdir()
        before = controls(PROJECT)
        run("gcloud", "firestore", "export", prefix, "--project", PROJECT,
            "--database=(default)", "--quiet")
        run("gcloud", "storage", "cp", "--recursive", prefix, str(root / "firestore"),
            "--project", PROJECT)
        run("firebase", "auth:export", str(root / "auth/users.json"),
            "--format=json", "--project", PROJECT, "--non-interactive")
        run("rclone", "copy", args.r2_source, str(root / "r2"))
        run("rclone", "check", args.r2_source, str(root / "r2"), "--download")
        after = controls(PROJECT)
        if before != after:
            raise RuntimeError("School records changed during capture; retry during a quiet maintenance window")
        (root / "firestore/reconciliation.json").write_text(json.dumps(after, sort_keys=True), encoding="utf-8")
        (root / "manifest.json").write_text(json.dumps(manifest(root, stamp), indent=2), encoding="utf-8")
        count = verify(root)
        # Stream plaintext tar directly into age; no unencrypted tar on disk.
        partial = output.with_name(output.name + "." + uuid.uuid4().hex + ".partial")
        try:
            with partial.open("xb") as target:
                os.chmod(partial, 0o600)
                process = subprocess.Popen(["age", "-r", args.recipient],
                    stdin=subprocess.PIPE, stdout=target, stderr=subprocess.DEVNULL)
                try:
                    with tarfile.open(fileobj=process.stdin, mode="w|") as archive:
                        for section in (*SECTIONS, "manifest.json"):
                            archive.add(root / section, arcname=section)
                    process.stdin.close()
                    if process.wait():
                        raise RuntimeError("Encryption failed")
                    target.flush()
                    os.fsync(target.fileno())
                finally:
                    if process.poll() is None:
                        process.kill()
                        process.wait()
            # No overwrite even if another operator created the target.
            os.link(partial, output)
        finally:
            partial.unlink(missing_ok=True)
    result = {"encryptedBackup": True, "files": count, "bytes": output.stat().st_size,
              "sha256": digest(output), "managedExportRetained": True, "createdAt": stamp}
    print(json.dumps(result))
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    cap = sub.add_parser("capture")
    for option in ("bucket", "r2-source", "recipient", "output", "work-dir", "confirm"):
        cap.add_argument("--"+option, required=True)
    ver = sub.add_parser("verify-extracted")
    ver.add_argument("directory")
    args = parser.parse_args()
    if args.command == "capture":
        capture(args)
    else:
        print(json.dumps({"verifiedFiles": verify(args.directory), "readOnly": True}))

if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        # Keep paths and private data out of unattended logs.
        print("Backup stopped: " + type(exc).__name__)
        raise SystemExit(1)
