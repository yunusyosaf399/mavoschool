#!/usr/bin/env python3
"""Prepare or verify recovery in isolated staging. No production restore writes."""
import argparse
import json
from pathlib import Path
import shutil
import tempfile

from backup_recovery_checks import controls, staging_project
from production_backup import check_target, run
from scheduled_production_backup import private_dir
from verify_production_archive import verify_archive


def prepare(root, destination):
    # Only a new, operator-owned destination is accepted. On any copy or
    # validation failure remove only the directory created by this call.
    parent = private_dir(str(Path(destination).parent))
    target = parent / Path(destination).name
    target.mkdir(mode=0o700)
    try:
        from production_backup import verify
        shutil.copytree(root,target,dirs_exist_ok=True)
        verify(target)
    except BaseException:
        shutil.rmtree(target)
        raise
    return {"preparedForStaging": True}


def auth_identity(path):
    users=json.loads(Path(path).read_text(encoding="utf-8"))["users"]
    result={}
    for u in users:
        key=u["localId"]
        if not isinstance(key,str) or not key or key in result:
            raise ValueError("Invalid Auth user export")
        claims=u.get("customAttributes") or "{}"
        if isinstance(claims,str):
            claims=json.loads(claims)
        providers=sorted((p.get("providerId",""),p.get("rawId","")) for p in u.get("providerUserInfo",[]))
        result[key]={"email":u.get("email",""),"phone":u.get("phoneNumber",""),
            "disabled":bool(u.get("disabled")),"emailVerified":bool(u.get("emailVerified")),
            "claims":claims,"providers":providers}
    return result


def compare_staging(root, project, r2_target, source_bucket, confirmation):
    project=staging_project(project)
    if confirmation != "VERIFY ISOLATED STAGING":
        raise ValueError("Explicit isolated staging confirmation required")
    check_target("gs://staging-validation-only",r2_target)
    bucket=r2_target.split(":",1)[1]
    if bucket==source_bucket or not bucket.startswith("suffah-restore-"):
        raise ValueError("Use a dedicated staging R2 bucket, not the school files bucket")
    expected=json.loads((root/"firestore/reconciliation.json").read_text(encoding="utf-8"))
    actual=controls(project)
    # Backups made before the library module have no library control totals.
    # Accept missing new keys only if the restored collection is empty.
    for name in ('library_books','library_loans','library_borrowers','library_control','library_operations','finance_recurring_scholarships'):
        if name not in expected and actual.get(name)=={'count':0}:
            actual.pop(name)
    if actual!=expected:
        raise ValueError("Staging Firestore reconciliation differs from backup")
    with tempfile.TemporaryDirectory(prefix="staging-auth-",dir=root.parent) as temp:
        exported=Path(temp)/"users.json"
        run("firebase","auth:export",str(exported),"--format=json","--project",project,"--non-interactive")
        if auth_identity(root/"auth/users.json") != auth_identity(exported):
            raise ValueError("Staging Auth identity reconciliation differs from backup")
    # Verify both object sets and content in both directions. No copy or delete.
    run("rclone","check",str(root/"r2"),r2_target,"--download")
    return {"stagingProject":project,"firestoreControlTotalsMatched":True,
            "authIdentityMatched":True,"r2ContentsMatched":True,
            "passwordLoginVerified":False,"fullApplicationRecoveryVerified":False}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    sub=parser.add_subparsers(dest="action",required=True)
    prep=sub.add_parser("prepare")
    check=sub.add_parser("check-staging")
    for cmd in (prep,check):
        for option in ("archive","identity","sha256","work-dir"):
            cmd.add_argument("--"+option,required=True)
    prep.add_argument("--destination",required=True)
    for option in ("project","r2-target","source-bucket","confirm"):
        check.add_argument("--"+option,required=True)
    args=parser.parse_args()
    work=private_dir(args.work_dir)
    if args.action=="prepare":
        callback=lambda root:prepare(root,args.destination)
    else:
        staging_project(args.project)
        callback=lambda root:compare_staging(root,args.project,args.r2_target,args.source_bucket,args.confirm)
    print(json.dumps(verify_archive(args.archive,args.identity,args.sha256,work,inspect=callback)))


if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("Recovery stopped: "+type(exc).__name__)
        raise SystemExit(1)
