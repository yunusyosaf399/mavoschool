"""Read-only Firestore recovery control totals. Never imports or writes."""
import json
import re
import subprocess
from urllib.request import Request, urlopen

PROJECT = "suffah-high-school"
STAGING_PATTERN = r"suffah-restore-[a-z0-9][a-z0-9-]{2,13}"
COUNTS = (
    "students", "staff", "users", "classes", "student_enrollment_history",
    "attendance_days", "examinations", "academic_years", "dmc_cards",
    "finance_fee_bills", "finance_salary_bills", "finance_recurring_bills",
    "finance_ledger", "finance_student_advances", "finance_quick_payments",
    "finance_corrections", "finance_reversal_links", "finance_quick_reversal_links",
    "inventory_items", "inventory_sales", "inventory_payments",
    "parent_children", "parent_profiles", "staff_contracts", "parent_documents",
    "student_exit_clearances", "student_discipline_cases",
    "finance_fee_adjustments", "fee_concession_notices", "finance_recurring_scholarships",
    "library_books", "library_loans", "library_borrowers", "library_control", "library_operations",
)
SUMS = {
    "finance_fee_bills": ("amountMinor", "paidMinor"),
    "finance_salary_bills": ("amountMinor", "paidMinor"),
    "finance_recurring_bills": ("amountMinor", "paidMinor"),
    "finance_student_advances": ("balanceMinor",),
}


def staging_project(project):
    if project == PROJECT or not re.fullmatch(STAGING_PATTERN, project or ""):
        raise ValueError("Use a separately provisioned suffah-restore-* staging project")
    return project


def _request(project, token, collection, sums=(), direction=None):
    if project != PROJECT:
        staging_project(project)
    q = {"from": [{"collectionId": collection}]}
    if direction:
        q["where"] = {"fieldFilter": {"field": {"fieldPath": "direction"},
            "op": "EQUAL", "value": {"stringValue": direction}}}
    aggregates = [{"alias": "count", "count": {}}]
    aggregates += [{"alias": field, "sum": {"field": {"fieldPath": field}}} for field in sums]
    request = Request(
        f"https://firestore.googleapis.com/v1/projects/{project}/databases/(default)/documents:runAggregationQuery",
        data=json.dumps({"structuredAggregationQuery": {"structuredQuery": q, "aggregations": aggregates}}).encode(),
        headers={"Authorization": "Bearer "+token, "Content-Type":"application/json"}, method="POST")
    with urlopen(request, timeout=60) as response:
        rows = json.load(response)
    results = [r["result"]["aggregateFields"] for r in rows if "result" in r]
    if len(results)!=1:
        raise ValueError("Firestore aggregation returned no unique result")
    result = {}
    for alias in ("count", *sums):
        value = results[0].get(alias, {})
        if "integerValue" not in value:
            raise ValueError("Unexpected non-integer control total")
        result[alias] = int(value["integerValue"])
        if result[alias] < 0:
            raise ValueError("Unexpected negative control total")
    return result


def controls(project):
    if project != PROJECT:
        staging_project(project)
    # The access token stays in process memory and is never logged or stored.
    p = subprocess.run(["gcloud","auth","print-access-token"], capture_output=True, text=True, check=False)
    if p.returncode or not p.stdout.strip():
        raise RuntimeError("Google authorization unavailable")
    token = p.stdout.strip()
    data = {name:_request(project,token,name) for name in COUNTS}
    for name,fields in SUMS.items():
        # Compare separately obtained counts so missing fields cannot hide
        # entire records when the sum aggregation selects indexed values.
        for field in fields:
            total = _request(project,token,name,(field,))
            if total["count"] != data[name]["count"]:
                raise ValueError("Financial control count differs")
            data[name][field] = total[field]
    for direction in ("credit","debit"):
        data["ledger_"+direction] = _request(project,token,"finance_ledger",("amountMinor",),direction)
    if data["ledger_credit"]["count"]+data["ledger_debit"]["count"] != data["finance_ledger"]["count"]:
        raise ValueError("Unknown finance ledger direction")
    return data
