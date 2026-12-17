"""Test Cardio Anki tree membership, multi-reading selection, rollover and outside isolation."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import anki_queue as worker


class QueueBoundary(unittest.TestCase):
    def test_readings_define_tree_wide_selection(self):
        root = "Cardio Anki"
        guideline = root + "::Guidelines::2025 — Acute Coronary Syndromes"
        trial = root + "::Trials::CURE"
        later = root + "::Trials::PROMISE"
        decks = {1: guideline, 2: guideline, 3: trial, 4: later, 5: "ABIM",
                 6: "Cardio Anki Archive", 7: root, 8: "Critical Care", 9: later,
                 10: root + "::On Track Assignments"}
        active = {2, 4, 5, 6, 7}
        queries = {root: {1, 2, 3, 4, 7, 9, 10}, guideline: {1, 2}, trial: {3}, later: {4, 9}}
        tag = "ontrack::podcast::" + "1" * 24

        def find(query):
            if query == worker.deck_query(root) + " tag:" + tag:
                return {10}
            if query == "":
                return set(decks)
            if query == "-is:suspended":
                return set(active)
            for name, ids in queries.items():
                if query.startswith(worker.deck_query(name)):
                    return set(ids)
            return set()

        def details(ids):
            return [dict(cardId=i, deckName=decks[i], type=2 if i in {4, 9} else 0, due=i,
                         fields={"Source": {"value": "Section 7" if i in {1,4} else "Section 8"}}) for i in ids]

        def api(action, **params):
            if action == "deckNames":
                return list(decks.values())
            if action == "getReviewsOfCards":
                return {str(cid): [] for cid in params["cards"]}
            if action == "getActiveProfile":
                return "Zanki"
            if action in ("suspend", "unsuspend"):
                self.assertTrue(set(params["cards"]) <= queries[root])
                if action == "suspend":
                    active.difference_update(params["cards"])
                else:
                    active.update(params["cards"])
            else:
                self.assertEqual(action, "sync")

        def reading(deck):
            return dict(deck=deck, section="Assignment", number="trial" if deck == trial else "7")

        plan = dict(date="2026-11-27", readings=[reading(guideline), reading(trial)],
                    dailyLimit=2, dueLimit=50, reviewsOnly=False)
        with tempfile.TemporaryDirectory() as tmp, patch.object(worker, "ROOT", Path(tmp)), \
                patch.object(worker, "STATE", Path(tmp) / "state.json"), patch.object(worker, "cards", find), \
                patch.object(worker, "card_details", details), patch.object(worker, "api", api), \
                patch.object(worker, "transfer"):
            ledger = {}
            worker.reconcile(plan, ledger, False)
            self.assertEqual(active, {1, 3, 5, 6})
            worker.reconcile(plan, ledger, False)
            self.assertEqual(active, {1, 3, 5, 6})
            worker.reconcile(dict(plan, readings=[reading(trial)]), ledger, False)
            self.assertEqual(active, {3, 5, 6})
            worker.reconcile(dict(plan, readings=[dict(deck=None, number="podcast", section="Episode", assignmentTag=tag)]), ledger, False)
            self.assertEqual(active, {5, 6, 10})
            with self.assertRaises(RuntimeError):
                worker.reconcile(dict(plan, readings=[reading("ABIM")]), ledger, False)
            with self.assertRaises(RuntimeError):
                worker.reconcile(dict(plan, readings=[reading(root + "::Missing")]), ledger, False)
            self.assertEqual(active, {5, 6, 10})
            worker.reconcile(dict(plan, readings=[reading(later)], reviewsOnly=True), ledger, False)
            self.assertEqual(active, {4, 5, 6})
            worker.reconcile(dict(plan, readings=[reading(None)]), ledger, False)
            self.assertEqual(active, {5, 6})
            # A collection sync can separately remove an already-suspended outside card.
            before = worker.outside_state(queries[root])
            del decks[8]
            with self.assertRaisesRegex(RuntimeError, "outside Cardio Anki"):
                worker.sync_and_check_outside(before)


class VerifiedReviewTests(unittest.TestCase):
    def test_answered_assignment_survives_queue_refresh(self):
        from datetime import datetime
        from zoneinfo import ZoneInfo
        today = "2026-11-27"
        stamp = datetime(2026, 11, 27, 12, tzinfo=ZoneInfo("America/New_York")).timestamp()
        plan = dict(date=today, reviewsOnly=False, readings=[dict(number="2.1", deck="Cardio Anki::ACS")])
        ledger = {}
        events = {"100": [], "200": [{"id": int((stamp - 86400) * 1000), "ease": 3}],
                  "300": [{"id": int((stamp - 20) * 1000), "ease": 3}]}
        def api(action, **params):
            self.assertEqual(action, "getReviewsOfCards")
            return {str(cid): events[str(cid)] for cid in params["cards"]}
        with patch.object(worker, "api", api), patch.object(worker.time, "time", return_value=stamp):
            self.assertEqual(worker.study_progress(plan, ledger, {100, 200}, {100, 200}),
                             dict(required=2, answered=0))
            events["100"].append({"id": int((stamp - 5) * 1000), "ease": 1})
            self.assertEqual(worker.study_progress(plan, ledger, {200}, {100, 200, 300}),
                             dict(required=2, answered=1))
            events["200"].append({"id": int((stamp - 3) * 1000), "ease": 3})
            self.assertEqual(worker.study_progress(plan, ledger, set(), {100, 200, 300}),
                             dict(required=2, answered=2))


if __name__ == "__main__":
    unittest.main()
