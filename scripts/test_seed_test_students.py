import unittest
from collections import Counter
from seed_test_students import plan, CLASSES, require_seed_feed_safe

class SeedPlanTest(unittest.TestCase):
    def test_100(self):
        rows=plan(100)
        self.assertEqual(len(rows),100)
        self.assertEqual(len(set(n for n,c in rows)),100)
        counts=Counter(c for n,c in rows)
        self.assertEqual(set(counts),set(CLASSES))
        self.assertEqual(sorted(counts.values()),[9]*10+[10])
    def test_bounds(self):
        for n in [0,101]:
            with self.assertRaises(ValueError):
                plan(n)

    def test_feed_guard(self):
        require_seed_feed_safe(None)
        require_seed_feed_safe({'enabled':False,'mode':'staging_snapshot'})
        for head in [{'enabled':True,'mode':'atomic_v1'},{},{'enabled':False,'mode':'atomic_v1'}]:
            with self.assertRaises(RuntimeError):
                require_seed_feed_safe(head)
