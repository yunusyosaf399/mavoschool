#!/usr/bin/env python3
"""Publish one closed month's aggregate-only analytics, from a fixed Firestore read time.

Manual execution only. No source data is modified, and no student-level data
or receipt details are stored in the summary. A failed/limited scan publishes nothing.
"""
import argparse
import datetime as dt
import json
import math
import os
import re
import subprocess
import urllib.error
import urllib.parse
import urllib.request

PROJECT = "suffah-high-school"
COLLECTION = "school_analytics_months"
STATUSES = ("present", "absent", "late", "leave", "unmarked")
MAX_SAFE = 2**53 - 1

def integer(n):
    if type(n) is not int or not 0 <= n <= MAX_SAFE:
        raise ValueError("Invalid nonnegative integer source field or total")
    return n

def month_bounds(month):
    if not re.fullmatch(r"[0-9]{4}-(0[1-9]|1[0-2])", month):
        raise ValueError("Month must be YYYY-MM")
    start = dt.date.fromisoformat(month + "-01")
    end = dt.date(start.year + (start.month == 12), start.month % 12 + 1, 1)
    return start.isoformat(), end.isoformat()

def encode(v):
    if isinstance(v, bool):
        return {"booleanValue": v}
    if type(v) is int:
        return {"integerValue": str(integer(v))}
    if isinstance(v, str):
        return {"stringValue": v}
    if isinstance(v, dict):
        return {"mapValue": {"fields": {k: encode(x) for k, x in v.items()}}}
    raise ValueError("Unsupported aggregate value")

def decode(v):
    if "integerValue" in v:
        return int(v["integerValue"])
    if "stringValue" in v:
        return v["stringValue"]
    if "timestampValue" in v:
        return v["timestampValue"]
    if "booleanValue" in v:
        return v["booleanValue"]
    return None

def field(name, op, value):
    return {"fieldFilter": {"field": {"fieldPath": name}, "op": op,
                            "value": {"stringValue": value}}}

class Firestore:
    def __init__(self, token, budget, read_at):
        self.token, self.budget, self.read_at = token, budget, read_at
        self.reads = 0
        self.root = f"projects/{PROJECT}/databases/(default)/documents"
        self.base = "https://firestore.googleapis.com/v1/" + self.root

    def request(self, path, body=None, method=None, allow_missing=False):
        req = urllib.request.Request(self.base + path,
            data=None if body is None else json.dumps(body).encode(),
            headers={"Authorization": "Bearer " + self.token,
                     "Content-Type": "application/json"}, method=method)
        try:
            with urllib.request.urlopen(req, timeout=60) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            if allow_missing and error.code == 404:
                return None
            # Do not expose source records, credentials, or server error bodies.
            raise RuntimeError(f"Firestore HTTP {error.code}") from None

    def charge(self, count):
        self.reads += max(1, count)
        if self.reads > self.budget:
            raise RuntimeError("Configured read budget exhausted; nothing published")

    def query(self, collection, fields, filters=(), parent="", order_field=None):
        cursor = None
        while True:
            remaining = self.budget - self.reads
            if remaining <= 0:
                raise RuntimeError("Configured read budget exhausted; nothing published")
            size = min(200, remaining)
            order = ([{"field": {"fieldPath": order_field}, "direction": "ASCENDING"}]
                     if order_field else [])
            order.append({"field": {"fieldPath": "__name__"}, "direction": "ASCENDING"})
            q = {"from": [{"collectionId": collection}],
                 "select": {"fields": [{"fieldPath": name}
                    for name in sorted(set(fields) | ({order_field} if order_field else set()))]},
                 "orderBy": order, "limit": size}
            if len(filters) == 1:
                q["where"] = filters[0]
            elif filters:
                q["where"] = {"compositeFilter": {"op": "AND", "filters": list(filters)}}
            if cursor is not None:
                q["startAt"] = {"values": cursor, "before": False}
            path = "/" + urllib.parse.quote(parent, safe="/") if parent else ""
            response = self.request(path + ":runQuery",
                {"structuredQuery": q, "readTime": self.read_at})
            if not isinstance(response, list):
                raise RuntimeError("Unexpected query response")
            docs = [row["document"] for row in response if "document" in row]
            self.charge(len(docs))
            for raw in docs:
                yield raw["name"].removeprefix(self.root + "/"), {
                    k: decode(v) for k, v in raw.get("fields", {}).items()}
            if len(docs) < size:
                return
            last = docs[-1]
            cursor = ([last["fields"][order_field]] if order_field else [])
            cursor.append({"referenceValue": last["name"]})

    def count(self, collection, filters=(), parent=""):
        # A count scans index entries rather than returning student records.
        # Reserve at least one estimated read before sending each request.
        if self.reads >= self.budget:
            raise RuntimeError("Configured read budget exhausted; nothing published")
        q = {"from": [{"collectionId": collection}]}
        if len(filters) == 1:
            q["where"] = filters[0]
        elif filters:
            q["where"] = {"compositeFilter": {"op": "AND", "filters": list(filters)}}
        path = "/" + urllib.parse.quote(parent, safe="/") if parent else ""
        response = self.request(path + ":runAggregationQuery", {
            "structuredAggregationQuery": {
                "structuredQuery": q,
                "aggregations": [{"alias": "n", "count": {}}],
            },
            "readTime": self.read_at,
        })
        if not isinstance(response, list):
            raise RuntimeError("Unexpected aggregation response")
        results = [row["result"]["aggregateFields"]["n"] for row in response if "result" in row]
        if len(results) != 1 or "integerValue" not in results[0]:
            raise RuntimeError("Missing or incomplete aggregation result")
        count = integer(int(results[0]["integerValue"]))
        # An estimate, not a billing cap: actual scanned index entries can differ.
        self.charge(math.ceil(count / 1000))
        return count

    def publish(self, month, summary):
        if self.reads >= self.budget:
            raise RuntimeError("No read budget remains for publication guard")
        path = f"/{COLLECTION}/{month}"
        old = self.request(path, allow_missing=True)
        self.charge(1)
        if old:
            previous = old.get("fields", {}).get("sourceReadAt", {}).get("timestampValue")
            if previous and dt.datetime.fromisoformat(previous.replace("Z", "+00:00")) >= dt.datetime.fromisoformat(self.read_at.replace("Z", "+00:00")):
                raise RuntimeError("Refusing to overwrite an equally recent or newer summary")
            precondition = {"updateTime": old["updateTime"]}
        else:
            precondition = {"exists": False}
        fields = {k: encode(v) for k, v in summary.items()}
        fields["sourceReadAt"] = {"timestampValue": self.read_at}
        if len(json.dumps(fields).encode()) > 450000:
            raise RuntimeError("Aggregate exceeds safe document size")
        self.request(":commit", {"writes": [{
            "update": {"name": self.root + path, "fields": fields},
            "currentDocument": precondition,
            "updateTransforms": [{"fieldPath": "publishedAt", "setToServerValue": "REQUEST_TIME"}]
        }]})

def empty_bill():
    return {"billed": 0, "paid": 0, "outstanding": 0}

def add_bill(target, row):
    amount, paid = integer(row["amountMinor"]), integer(row["paidMinor"])
    for key, value in (("billed", amount), ("paid", paid), ("outstanding", max(0, amount-paid))):
        target[key] = integer(target[key] + value)

def build(db, month):
    start, end = month_bounds(month)
    fee_categories, other_types = {}, {}
    totals, salary, expense = empty_bill(), empty_bill(), empty_bill()
    credit = debit = non_salary = 0
    for _, row in db.query("finance_ledger", ["direction", "category", "amountMinor"],
                           [field("postedMonth", "EQUAL", month)]):
        amount = integer(row["amountMinor"])
        if row["direction"] == "credit":
            credit = integer(credit + amount)
        elif row["direction"] == "debit":
            debit = integer(debit + amount)
            if row["category"] != "salary":
                non_salary = integer(non_salary + amount)
        else:
            raise ValueError("Invalid ledger direction")
    for collection, target in (("finance_fee_bills", totals),
                               ("finance_salary_bills", salary),
                               ("finance_recurring_bills", expense)):
        for _, row in db.query(collection, ["category", "subcategory", "amountMinor", "paidMinor"],
                               [field("month", "EQUAL", month)]):
            add_bill(target, row)
            if collection == "finance_fee_bills":
                category = row["category"]
                if category not in ("tuition", "transport", "one_time"):
                    raise ValueError("Unexpected fee category")
                add_bill(fee_categories.setdefault(category, empty_bill()), row)
                subtype = row.get("subcategory")
                if category == "one_time" and subtype:
                    if not isinstance(subtype, str) or len(subtype.encode()) > 500:
                        raise ValueError("Invalid fee type")
                    other_types[subtype] = integer(other_types.get(subtype, 0) + row["amountMinor"])
    counts = {status: 0 for status in STATUSES}
    daily = {}
    registers = 0
    for path, day in db.query("attendance_days", ["date"],
            [field("date", "GREATER_THAN_OR_EQUAL", start), field("date", "LESS_THAN", end)],
            order_field="date"):
        date = day["date"]
        if dt.date.fromisoformat(date).isoformat() != date or not start <= date < end:
            raise ValueError("Invalid attendance register date")
        registers += 1
        bucket = daily.setdefault(date, {status: 0 for status in STATUSES})
        # All six count queries share the same fixed read timestamp.
        # Reconcile the unfiltered count so missing/invalid status documents
        # can never silently disappear from the published summary.
        total = db.count("marks", parent=path)
        by_status = {status: db.count("marks", [field("status", "EQUAL", status)], parent=path)
                     for status in STATUSES}
        if sum(by_status.values()) != total:
            raise ValueError("Invalid or missing attendance mark status")
        for status, value in by_status.items():
            counts[status] = integer(counts[status] + value)
            bucket[status] = integer(bucket[status] + value)
    return {"schemaVersion": 1, "month": month, "complete": True,
            "finance": {"credit": credit, "debit": debit, "nonSalaryDebits": non_salary,
                        "fees": totals, "feeCategories": fee_categories, "otherFeeTypes": other_types,
                        "salary": salary, "expenses": expense},
            "attendance": {"registerCount": registers, "counts": counts, "days": daily}}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--month", required=True)
    parser.add_argument("--budget", type=int, default=12000)
    parser.add_argument("--publish", action="store_true")
    args = parser.parse_args()
    month_bounds(args.month)
    school_month = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=5)).strftime("%Y-%m")
    if args.month >= school_month:
        raise SystemExit("Only completed calendar months may be summarized")
    if not 100 <= args.budget <= 20000:
        raise SystemExit("Read budget must be between 100 and 20000")
    token = subprocess.check_output(["gcloud", "auth", "print-access-token"], text=True).strip()
    # All pages and subcollections use the exact same past read timestamp.
    read_at = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(seconds=5)).isoformat(timespec="microseconds").replace("+00:00", "Z")
    db = Firestore(token, args.budget, read_at)
    result = build(db, args.month)
    if args.publish:
        db.publish(args.month, result)
    print(f"{args.month}: {'published' if args.publish else 'preview only'}; estimated document reads {db.reads}/{args.budget}; source {read_at}")
    print("No individual records or receipts were persisted.")
    print("Budget excludes possible index-entry and service overhead.")

if __name__ == "__main__":
    main()
