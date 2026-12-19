#!/usr/bin/env python3
"""Add only the approved finance indexes. Never delete or replace live indexes."""
import json
import subprocess
import time
from pathlib import Path

PROJECT = "suffah-high-school"
DATABASE = "(default)"
TARGETS = {
    ("finance_fee_bills", ("status", "month")),
    ("finance_fee_bills", ("studentId", "status", "month")),
    ("finance_salary_bills", ("status", "month")),
    ("finance_salary_bills", ("staffId", "status")),
    ("finance_salary_bills", ("staffId", "status", "month")),
}

def run(*args):
    return subprocess.check_output(
        ["gcloud", "firestore", "indexes", "composite", *args,
         "--project=" + PROJECT, "--database=" + DATABASE, "--quiet"],
        text=True,
    )

def signature(index):
    fields = index.get("fields", [])
    if any(f.get("order") != "ASCENDING" for f in fields
           if f.get("fieldPath") != "__name__"):
        return None
    if index.get("queryScope") != "COLLECTION":
        return None
    name = index.get("name", "")
    group = index.get("collectionGroup") or (
        name.split("/collectionGroups/")[1].split("/")[0]
        if "/collectionGroups/" in name else ""
    )
    return group, tuple(f["fieldPath"] for f in fields if f.get("fieldPath") != "__name__")

def existing():
    return {signature(i): i.get("state", "UNKNOWN")
            for i in json.loads(run("list", "--format=json"))}

def main():
    config = json.loads(Path("firestore.indexes.json").read_text())
    defined = {signature(i) for i in config["indexes"]}
    if not TARGETS <= defined:
        raise RuntimeError("Approved finance indexes must also exist in the repository configuration.")
    live = existing()
    for group, fields in sorted(TARGETS):
        if (group, fields) in live:
            print("Already present:", group, ",".join(fields), flush=True)
            continue
        run("create", "--collection-group=" + group, "--query-scope=collection",
            *("--field-config=field-path=" + f + ",order=ascending" for f in fields),
            "--async")
        print("Creation requested:", group, ",".join(fields), flush=True)
    # A requested index is not yet usable. Fail visibly if it is not READY.
    deadline = time.monotonic() + 15 * 60
    while True:
        live = existing()
        states = {key: live.get(key, "PENDING") for key in TARGETS}
        for (group, fields), state in sorted(states.items()):
            print(group, ",".join(fields), state, flush=True)
        if all(state == "READY" for state in states.values()):
            return
        if any(state == "NEEDS_REPAIR" for state in states.values()):
            raise RuntimeError("An index requires repair in Firebase Console.")
        if time.monotonic() >= deadline:
            raise TimeoutError("Index readiness was not confirmed. Inspect Firebase Console and rerun.")
        time.sleep(20)

if __name__ == "__main__":
    main()
