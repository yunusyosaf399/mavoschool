#!/usr/bin/env python3
"""Run scheduled backups on an approved Linux operator host, not GitHub."""
import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
from types import SimpleNamespace
import uuid

from production_backup import capture, check_target, digest, run


def utc():
    return datetime.now(timezone.utc).isoformat()


def private_dir(value):
    path = Path(value).expanduser()
    if not path.is_absolute() or path.is_symlink() or not path.is_dir():
        raise ValueError("Use an existing absolute private directory")
    if path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o077:
        raise ValueError("Backup directories must be owned by the operator with mode 0700")
    return path.resolve()


def configuration(path):
    path = Path(path)
    if path.is_symlink() or not path.is_file() or path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o077:
        raise ValueError("Use a private operator-owned configuration file (0600)")
    c = json.loads(path.read_text(encoding="utf-8"))
    if c.get("confirm") != "BACK UP SUFFAH PRODUCTION" or c.get("enabled") is not True:
        raise ValueError("Production backup schedule is not explicitly enabled")
    check_target(c["bucket"], c["r2_source"])
    # Independent destination is an explicitly provisioned rclone bucket.
    check_target(c["bucket"], c["archive_remote"])
    if c["r2_source"].split(":",1)[1] == c["archive_remote"].split(":",1)[1]:
        raise ValueError("Never write encrypted archives into the live files bucket")
    if c["bucket"].split("://",1)[1] == c["archive_remote"].split(":",1)[1]:
        raise ValueError("Archive destination must be separate from the managed export bucket")
    if not re.fullmatch(r"age1[a-z0-9]{50,100}", c["recipient"]):
        raise ValueError("Supply an age public recipient only")
    for field in ("output_dir","work_dir"):
        c[field] = private_dir(c[field])
    if c["output_dir"] == c["work_dir"] or c["output_dir"] in c["work_dir"].parents or c["work_dir"] in c["output_dir"].parents:
        raise ValueError("Keep encrypted archive storage separate from temporary plaintext work")
    return c


def write_evidence(path, data):
    partial = path.with_name(path.name+"."+uuid.uuid4().hex+".tmp")
    try:
        with partial.open("x", encoding="utf-8") as file:
            os.chmod(partial,0o600)
            json.dump(data,file,indent=2)
            file.flush()
            os.fsync(file.fileno())
        os.replace(partial,path)
        # Also make the directory entry durable before the next step.
        fd=os.open(path.parent,os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    finally:
        partial.unlink(missing_ok=True)


def remote_digest(target):
    h=hashlib.sha256()
    size=0
    process=subprocess.Popen(["rclone","cat",target],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL)
    try:
        for chunk in iter(lambda:process.stdout.read(1024*1024),b""):
            h.update(chunk)
            size+=len(chunk)
        process.stdout.close()
        if process.wait():
            raise RuntimeError("Independent encrypted copy could not be read")
        return h.hexdigest(),size
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()


def replicate(c, evidence):
    name=evidence["archive"]
    if not re.fullmatch(r"suffah-[0-9]{8}T[0-9]{6}Z-[a-f0-9]{12}\.tar\.age",name):
        raise ValueError("Invalid archive name in receipt")
    path=c["output_dir"]/name
    expected=evidence["sha256"]
    if (not path.is_file() or path.is_symlink() or not re.fullmatch(r"[a-f0-9]{64}",expected)
        or digest(path)!=expected or path.stat().st_size!=evidence["bytes"]):
        raise ValueError("Local encrypted backup no longer matches the capture receipt")
    target=c["archive_remote"]+"/"+name
    run("rclone","copyto",str(path),target,"--immutable")
    actual,size=remote_digest(target)
    if actual!=expected or size!=evidence["bytes"]:
        raise ValueError("Independent copy checksum mismatch")
    result={**evidence,"independentCopyVerified":True,"verifiedAt":utc(),
            "archiveRecoveryVerified":False,"liveRestorePerformed":False}
    write_evidence(c["output_dir"]/(name+".receipt.json"),result)
    return result


def scheduled(c):
    folder=c["output_dir"]
    lock=folder/".backup.lock"
    fd=os.open(lock,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,"w") as stream:
        fcntl.flock(stream,fcntl.LOCK_EX|fcntl.LOCK_NB)
        status=folder/"latest-status.json"
        try:
            # Repair incomplete replication first. Never silently claim a
            # capture with only one encrypted copy is a successful daily run.
            pending=sorted(folder.glob("suffah-*.tar.age.receipt.json"))
            for item in pending:
                if item.is_symlink():
                    raise ValueError("Unsafe receipt")
                evidence=json.loads(item.read_text(encoding="utf-8"))
                if evidence.get("independentCopyVerified") is not True:
                    result=replicate(c,evidence)
                    write_evidence(status,{"state":"two_copies_verified",**result})
            # A newly completed backup is mandatory for this invocation.
            name="suffah-"+datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")+"-"+uuid.uuid4().hex[:12]+".tar.age"
            result=capture(SimpleNamespace(bucket=c["bucket"],r2_source=c["r2_source"],recipient=c["recipient"],
                output=str(folder/name),work_dir=str(c["work_dir"]),confirm=c["confirm"]))
            evidence={**result,"archive":name,"independentCopyVerified":False}
            write_evidence(folder/(name+".receipt.json"),evidence)
            result=replicate(c,evidence)
            write_evidence(status,{"state":"two_copies_verified",**result})
            print(json.dumps({"state":"two_copies_verified","files":result["files"],"bytes":result["bytes"],"sha256":result["sha256"]}))
            return result
        except Exception as exc:
            write_evidence(status,{"state":"failed","checkedAt":utc(),"errorType":type(exc).__name__})
            raise


def main():
    os.umask(0o077)
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config",required=True)
    parser.add_argument("--check-config",action="store_true")
    args=parser.parse_args()
    c=configuration(args.config)
    if args.check_config:
        print("Local configuration validated; cloud access and recovery not tested.")
    else:
        scheduled(c)


if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("Scheduled backup stopped: "+type(exc).__name__)
        raise SystemExit(1)
