"""Offline regression tests: no Firebase credentials or network required."""
import unittest
from unittest.mock import patch
import publish_school_analytics as analytics


class FakeDatabase:
    def query(self, collection, fields, filters=(), parent="", order_field=None):
        rows = {
            "finance_ledger": [
                ("credit", {"direction": "credit", "category": "tuition", "amountMinor": 900}),
                ("debit", {"direction": "debit", "category": "salary", "amountMinor": 100}),
                ("expense", {"direction": "debit", "category": "supplies", "amountMinor": 50}),
            ],
            "finance_fee_bills": [
                ("fee", {"category": "tuition", "amountMinor": 1000, "paidMinor": 900}),
                ("other", {"category": "one_time", "subcategory": "Books", "amountMinor": 200, "paidMinor": 0}),
            ],
            "finance_salary_bills": [("salary", {"amountMinor": 150, "paidMinor": 100})],
            "finance_recurring_bills": [],
            "attendance_days": [("attendance_days/a", {"date": "2026-11-02"})],
            "marks": [("a", {"status": "present"}), ("b", {"status": "absent"})],
        }
        yield from rows[collection]

    def count(self, collection, filters=(), parent=""):
        assert collection == "marks" and parent == "attendance_days/a"
        return 2 if not filters else int(filters[0]["fieldFilter"]["value"]["stringValue"] in ("present", "absent"))


class PublisherTests(unittest.TestCase):
    def test_closed_month_aggregation(self):
        result = analytics.build(FakeDatabase(), "2026-11")
        self.assertTrue(result["complete"])
        finance = result["finance"]
        self.assertEqual(finance["fees"], {"billed": 1200, "paid": 900, "outstanding": 300})
        self.assertEqual(finance["credit"], 900)
        self.assertEqual(finance["debit"], 150)
        self.assertEqual(finance["nonSalaryDebits"], 50)
        self.assertEqual(finance["otherFeeTypes"], {"Books": 200})
        self.assertEqual(result["attendance"]["registerCount"], 1)
        self.assertEqual(result["attendance"]["counts"]["present"], 1)
        self.assertEqual(result["attendance"]["counts"]["absent"], 1)
        self.assertEqual(result["attendance"]["days"]["2026-11-02"], result["attendance"]["counts"])

    def test_invalid_status_blocks_summary(self):
        class Invalid(FakeDatabase):
            def count(self, collection, filters=(), parent=""):
                return 3 if not filters else super().count(collection, filters, parent)
        with self.assertRaises(ValueError):
            analytics.build(Invalid(), "2026-11")

    def test_count_uses_fixed_read_time_and_estimated_budget(self):
        db = analytics.Firestore("fake", 100, "2026-12-01T00:00:00Z")
        with patch.object(db, "request", return_value=[
            {"result": {"aggregateFields": {"n": {"integerValue": "1001"}}}}
        ]) as request:
            self.assertEqual(db.count("marks", parent="attendance_days/a"), 1001)
            self.assertEqual(db.reads, 2)
            path, body = request.call_args.args
            self.assertEqual(path, "/attendance_days/a:runAggregationQuery")
            self.assertEqual(body["readTime"], db.read_at)
        with patch.object(db, "request", return_value=[{"readTime": db.read_at}]):
            with self.assertRaises(RuntimeError):
                db.count("marks", parent="attendance_days/a")

    def test_month_bounds(self):
        self.assertEqual(analytics.month_bounds("2026-12"), ("2026-12-01", "2027-01-01"))
        with self.assertRaises(ValueError):
            analytics.month_bounds("2026-13")

    def test_invalid_integer(self):
        for value in (-1, True, 1.5, 2**53):
            with self.subTest(value=value), self.assertRaises(ValueError):
                analytics.integer(value)

    def test_budget_exhaustion_blocks_publication(self):
        db = analytics.Firestore("fake", 100, "2026-12-01T00:00:00Z")
        db.charge(100)
        with patch.object(db, "request") as request:
            with self.assertRaises(RuntimeError):
                db.publish("2026-11", {})
            request.assert_not_called()

    def test_newer_summary_not_overwritten(self):
        db = analytics.Firestore("fake", 100, "2026-12-01T00:00:00Z")
        old = {"fields": {"sourceReadAt": {"timestampValue": "2026-12-02T00:00:00Z"}}}
        with patch.object(db, "request", return_value=old) as request:
            with self.assertRaises(RuntimeError):
                db.publish("2026-11", {})
            self.assertEqual(request.call_count, 1)

    def test_failed_scan_never_publishes(self):
        with patch("sys.argv", ["publisher", "--month", "2020-01", "--publish"]), \
             patch.object(analytics.subprocess, "check_output", return_value="fake"), \
             patch.object(analytics, "build", side_effect=RuntimeError("scan failed")), \
             patch.object(analytics.Firestore, "publish") as publish:
            with self.assertRaises(RuntimeError):
                analytics.main()
            publish.assert_not_called()


if __name__ == "__main__":
    unittest.main()
