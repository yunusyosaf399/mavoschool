#!/usr/bin/env python3
"""Verify an age archive in a disposable private directory; no cloud writes."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile

from production_backup import SECTIONS, digest, verify


def extract_verified(stream, root, *, max_bytes=1024**4, max_entries=1000000):
    root = Path(root)
    if not root.is_dir() or root.is_symlink() or any(root.iterdir()):
        raise ValueError("Recovery directory must be empty and private")
    seen = set()
    total = 0
    with tarfile.open(fileobj=stream, mode="r|*") as archive:
        for member in archive:
            name = member.name
            parts = name.split("/")
            if (not name or "\\" in name or ":" in name or
                any(p in ("", ".", "..") for p in parts) or
                parts[0] not in (*SECTIONS, "manifest.json") or
                (parts[0] == "manifest.json" and len(parts) != 1) or
                name in seen or len(seen) >= max_entries):
                raise ValueError("Unsafe or duplicate archive path")
            seen.add(name)
            path = root.joinpath(*parts)
            if member.isdir() and parts[0] != "manifest.json":
                path.mkdir(parents=True, exist_ok=True, mode=0o700)
            elif member.isfile() and (len(parts)>1 or name=="manifest.json"):
                total += member.size
                if total > max_bytes or member.size < 0:
                    raise ValueError("Recovery size limit exceeded")
                path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
                source = archive.extractfile(member)
                if source is None:
                    raise ValueError("Missing archive file")
                with source, path.open("xb") as target:
                    os.chmod(path, 0o600)
                    shutil.copyfileobj(source, target, length=1024*1024)
                if path.stat().st_size != member.size:
                    raise ValueError("Incomplete archive member")
            else:
                raise ValueError("Unsupported archive entry")
    return verify(root)


def verify_archive(archive, identity, expected_digest, work_dir, *, inspect=None):
    archive, identity, work_dir = map(Path, (archive, identity, work_dir))
    if not re.fullmatch(r"[a-fA-F0-9]{64}", expected_digest or ""):
        raise ValueError("An independently recorded ciphertext SHA-256 is required")
    if not archive.is_file() or archive.is_symlink() or digest(archive) != expected_digest.lower():
        raise ValueError("Encrypted archive checksum mismatch")
    if not identity.is_file() or not work_dir.is_dir() or work_dir.is_symlink():
        raise ValueError("Recovery identity and private work directory are required")
    if os.name=="posix" and (work_dir.stat().st_uid != os.getuid() or work_dir.stat().st_mode & 0o077):
        raise ValueError("Recovery work directory must be operator-owned and private")
    with tempfile.TemporaryDirectory(prefix="suffah-rehearsal-", dir=work_dir) as folder:
        root = Path(folder)
        process = subprocess.Popen(["age", "-d", "-i", str(identity), str(archive)],
                                   stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            count = extract_verified(process.stdout, root)
            while process.stdout.read(1024*1024):
                pass
            process.stdout.close()
            if process.wait():
                raise ValueError("Archive decryption or authentication failed")
            users = json.loads((root/"auth/users.json").read_text(encoding="utf-8"))["users"]
            ids = [u.get("localId") for u in users if isinstance(u, dict)]
            if len(ids)!=len(users) or any(not isinstance(i,str) or not i for i in ids) or len(set(ids))!=len(ids):
                raise ValueError("Invalid or duplicate Auth user identifiers")
            result = {"archiveVerified": True, "files": count,
                      "authUsers": len(users),
                      "authPasswordHashesPresent": sum(bool(u.get("passwordHash")) for u in users),
                      "r2Files": sum(p.is_file() for p in (root/"r2").rglob("*")),
                      "sha256": expected_digest.lower(), "liveRestorePerformed": False}
            if inspect is not None:
                result.update(inspect(root))
            return result
        finally:
            if process.stdout and not process.stdout.closed:
                process.stdout.close()
            if process.poll() is None:
                process.kill()
                process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for option in ("archive", "identity", "sha256", "work-dir"):
        parser.add_argument("--"+option, required=True)
    args = parser.parse_args()
    print(json.dumps(verify_archive(args.archive,args.identity,args.sha256,args.work_dir)))


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("Recovery verification stopped: "+type(exc).__name__)
        raise SystemExit(1)
