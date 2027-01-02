"""Synthetic runs exercise the counting contract without the app or hardware."""
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "tally-seam-runs"


def event(kind, elapsed, step=None, **values):
    return dict(kind=kind, elapsed_ms=elapsed, step=step, version="takeover", needed=None,
                action=None, input=None, outcome=None, waiting=0, **values)


def run(version="takeover", extra=None):
    rows = [event("run_started", 0)]
    for step in range(1, 19):
        rows.append(event("step_started", step * 1000, step))
        rows[-1]["needed"] = json.dumps(["scan", "save", "resume"])
        if extra:
            rows.extend(extra(step))
        rows.append(event("step_ended", step * 1000 + 500, step))
    rows.append(event("run_finished", 19000))
    for row in rows:
        row["version"] = version
    return rows


def press(step, action="scan", outcome="rejected", waiting=1, elapsed=None):
    row = event("press", elapsed or step * 1000 + 100, step)
    row.update(action=action, outcome=outcome, waiting=waiting, input="key")
    return row


def fixture(path, rows):
    with sqlite3.connect(path) as conn:
        conn.execute("CREATE TABLE seam_interaction (id INTEGER PRIMARY KEY, session_id INTEGER, elapsed_ms INTEGER, recorded_at TEXT, version TEXT, step INTEGER, kind TEXT, action TEXT, input TEXT, surface TEXT, outcome TEXT, reason TEXT, item_id INTEGER, target_item_id INTEGER, needed TEXT, waiting INTEGER) STRICT")
        for row in rows:
            conn.execute(f"INSERT INTO seam_interaction ({','.join(row)}) VALUES ({','.join('?' for _ in row)})", list(row.values()))


class TallyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)

    def tally(self, *args, ok=True):
        result = subprocess.run([str(SCRIPT), "--json", *map(str, args)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0 if ok else 1, result.stderr or result.stdout)
        return json.loads(result.stdout)

    def test_exactly_three_distinct_runs_required(self):
        paths = []
        for version in ("takeover", "liveCollection"):
            for index in range(4):
                path = self.directory / f"{version}-{index}"
                rows = run(version)
                for row in rows:
                    row["recorded_at"] = f"synthetic-{version}-{index}"
                fixture(path, rows)
                paths.append(path)
        data = self.tally(*paths[:3], *paths[4:6], ok=False)
        self.assertEqual(data["tie_break"]["reason"], "no result: takeover 3 of 3, liveCollection 2 of 3")
        self.assertIsNone(data["tie_break"]["winner"])
        self.assertEqual(self.tally(*paths[:3], *paths[4:7])["tie_break"]["reason"], "equal slips and steps")
        self.tally(*paths, ok=False)

    def test_duplicate_file_or_record_is_named_and_excluded(self):
        a, b = self.directory / "original", self.directory / "copy"
        fixture(a, run())
        b.write_bytes(a.read_bytes())
        for duplicate in (a, b):
            data = self.tally(a, duplicate, ok=False)
            self.assertIn("duplicate run", data["runs"][1]["problems"])
            self.assertEqual(data["totals"]["takeover"]["runs"], 1)

    def test_unneeded_accepted_press_is_listed_without_a_slip(self):
        path = self.directory / "unneeded"
        fixture(path, run(extra=lambda s: [press(s, "flag", "accepted")] if s == 9 else []))
        row = self.tally(path, ok=False)["runs"][0]
        self.assertEqual(row["slips"], 0)
        self.assertEqual([p["action"] for p in row["unneeded_presses"]], ["flag"])

    def six_runs(self, a, b):
        paths = []
        for version, rows in (("takeover", a), ("liveCollection", b)):
            for index in range(3):
                path = self.directory / f"six-{version}-{index}"
                for row in rows:
                    row["recorded_at"] = f"synthetic-{version}-{index}"
                fixture(path, rows)
                paths.append(path)
        return paths

    def test_slips_needed_resume_waiting_and_all_deliberate_inputs(self):
        def extra(step):
            if step == 9:
                return [press(step), press(step, "resume", "ignored"), press(step, "flag"),
                        press(step, waiting=0), press(step, outcome="accepted")]
            if step in [8, 12, 18]:
                move = event("move", step * 1000 + 100, step)
                move["input"] = "pointer"
                return [press(step, "pause", "accepted"), move,
                        press(step, "scan", "ignored", 0), press(step, "flag")]
            return []
        path = self.directory / "known.spectro"
        fixture(path, run(extra=extra))
        data = self.tally(path, ok=False)
        row = data["runs"][0]
        self.assertEqual(row["slips"], 2)
        self.assertEqual(len(row["other_presses"]), 8)
        for step in ["8", "12", "18"]:
            self.assertEqual(row["lookups"][step], dict(steps=4, seconds=0.5))
        self.assertTrue(row["complete"])
        self.assertEqual(data["totals"]["takeover"]["steps"], 8)
        self.assertEqual(data["participants"], 1)
        self.assertEqual(data["planned_runs_per_version"], 3)

    def test_identical_inputs_count_equally_and_tie_break_omits_step_eight(self):
        paths = self.six_runs(run(extra=lambda s: [press(s, outcome="accepted")] if s == 8 else []), run("liveCollection"))
        data = self.tally(*paths)
        self.assertIsNone(data["tie_break"]["winner"])
        self.assertEqual(data["tie_break"]["reason"], "equal slips and steps")

    def test_fewer_slips_wins_before_lookup_steps_then_fewer_steps_wins(self):
        for slips in [True, False]:
            paths = self.six_runs(run(extra=lambda s: [press(s)] if s == 9 and slips else []),
                                  run("liveCollection", extra=lambda s: [press(s, outcome="accepted")] if s in [12, 18] else []))
            result = self.tally(*paths)["tie_break"]
            for path in paths:
                path.unlink()
            self.assertEqual(result["winner"], "liveCollection" if slips else "takeover")
            self.assertEqual(result["reason"], "fewer slips" if slips else "fewer steps across 12 and 18")

    def test_incomplete_abandoned_missing_step_and_no_record_are_named_and_excluded(self):
        cases = [run()[:-1], [r for r in run() if r["step"] != 3],
                 run()[:-1] + [event("run_abandoned", 19000)], []]
        for index, rows in enumerate(cases):
            path = self.directory / f"incomplete{index}"
            fixture(path, rows)
            data = self.tally(path, ok=False)
            self.assertIn(str(path), data["runs"][0]["run"])
            self.assertFalse(data["runs"][0]["complete"])
            self.assertEqual(data["totals"]["takeover"]["runs"], 0)
        path = self.directory / "no-table"
        sqlite3.connect(path).close()
        self.tally(path, ok=False)
        missing = self.directory / "missing"
        self.tally(missing, ok=False)
        self.assertFalse(missing.exists())

    def test_multiple_runs_and_different_lookup_times(self):
        a, b = run(), run("liveCollection")
        for row in b:
            if row["kind"] == "step_ended" and row["step"] == 12:
                row["elapsed_ms"] += 250
        path = self.directory / "two-runs"
        fixture(path, a + b)
        rows = self.tally(path, ok=False)["runs"]
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[1]["lookups"]["12"]["seconds"], 0.75)

    def test_read_only_preserves_main_file_and_reads_uncheckpointed_wal(self):
        path = self.directory / "wal ?#%.spectro"
        fixture(path, run())
        with sqlite3.connect(path) as writer:
            writer.execute("PRAGMA journal_mode=WAL")
            writer.execute("PRAGMA wal_autocheckpoint=0")
            writer.execute("UPDATE seam_interaction SET outcome='ignored', action='scan', waiting=1 WHERE kind='step_ended' AND step=9")
            writer.execute("UPDATE seam_interaction SET kind='press' WHERE kind='step_ended' AND step=9")
            writer.commit()
            before = {p.name: p.read_bytes() for p in self.directory.iterdir()}
            self.tally(path, ok=False)
            self.assertEqual(before, {p.name: p.read_bytes() for p in self.directory.iterdir()})
        # A checkpointed WAL-mode file has no sidecars; reading must not create them.
        before = {p.name: p.read_bytes() for p in self.directory.iterdir()}
        self.tally(path, ok=False)
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.directory.iterdir()})

    def compare_fixture(self, path, state="captured", cause="flagged_damaged", count=1, offset=0):
        with sqlite3.connect(path) as conn:
            conn.executescript("CREATE TABLE item(id INTEGER PRIMARY KEY,code TEXT,state TEXT,settled INTEGER); CREATE TABLE attempt(item_id INTEGER,outcome TEXT,cause TEXT); CREATE TABLE reading(item_id INTEGER);")
            conn.execute("INSERT INTO item VALUES(?, 'SC-001', ?, 0)", (1 + offset, state))
            conn.execute("INSERT INTO attempt VALUES(?, 'set_aside', ?)", (1 + offset, cause))
            conn.executemany("INSERT INTO reading VALUES(?)", [(1 + offset,)] * count)

    def test_compare_uses_codes_and_reports_each_difference(self):
        a, b = self.directory / "compare-a", self.directory / "compare-b"
        self.compare_fixture(a)
        self.compare_fixture(b, offset=10)
        self.assertTrue(self.tally("--compare", a, b)["comparison"]["match"])
        with sqlite3.connect(b) as conn:
            conn.execute("UPDATE item SET state='set_aside',settled=1")
            conn.execute("UPDATE attempt SET cause='skipped_mid_set'")
            conn.execute("INSERT INTO reading VALUES(11)")
        data = self.tally("--compare", a, b, ok=False)
        differences = data["comparison"]["differences"]
        self.assertEqual({d["field"] for d in differences}, {"state", "settled", "causes", "readings"})
        self.assertTrue(all(d["code"] == "SC-001" for d in differences))

    def test_compare_never_matches_an_empty_or_repeated_file(self):
        a, b = self.directory / "empty-a", self.directory / "empty-b"
        self.compare_fixture(a)
        self.assertFalse(self.tally("--compare", a, a, ok=False)["comparison"]["match"])
        self.compare_fixture(b)
        for path in (a, b):
            with sqlite3.connect(path) as conn:
                conn.execute("DELETE FROM item")
        self.assertFalse(self.tally("--compare", a, b, ok=False)["comparison"]["match"])

    def test_text_and_json_report_the_same_run_figures(self):
        path = self.directory / "text"
        fixture(path, run(extra=lambda s: [press(s)] if s == 9 else []))
        result = subprocess.run([str(SCRIPT), str(path)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("slips=1", result.stdout)
        self.assertIn("complete=yes", result.stdout)
        self.assertIn("8: 0 steps, 0.5 seconds", result.stdout)

    def test_order_uses_start_dates_and_preserves_winner(self):
        paths = self.six_runs(run(extra=lambda s: [press(s)] if s == 9 else []), run("liveCollection"))
        planned = [paths[i] for i in (0, 3, 4, 1, 2, 5)]
        for index, path in enumerate(planned):
            with sqlite3.connect(path) as conn:
                conn.execute("UPDATE seam_interaction SET recorded_at=? WHERE kind='run_started'", (f"2027-01-01T00:00:0{index}Z",))
        data = self.tally(*reversed(paths))
        self.assertTrue(data["run_order"]["matches"])
        with sqlite3.connect(planned[0]) as conn:
            conn.execute("UPDATE seam_interaction SET recorded_at='2027-01-01T00:00:09Z' WHERE kind='run_started'")
        data = self.tally(*paths)
        self.assertFalse(data["run_order"]["matches"])
        self.assertIn("order", data["run_order"]["warning"])
        self.assertEqual(data["tie_break"]["winner"], "liveCollection")
        text = subprocess.run([str(SCRIPT), *map(str, paths)], capture_output=True, text=True).stdout
        self.assertIn("WARNING", text)

    def test_expected_script_controls_are_not_unneeded(self):
        expected = {1: "start", 9: "resume", 13: "resume", 14: "review_now", 15: "choose_review", 16: "leave_set_aside", 17: "leave_review"}
        path = self.directory / "controls"
        fixture(path, run(extra=lambda s: [press(s, expected[s], "accepted")] if s in expected else []))
        self.assertEqual(self.tally(path, ok=False)["runs"][0]["unneeded_presses"], [])
        help_text = subprocess.run([str(SCRIPT), "--help"], capture_output=True, text=True).stdout
        self.assertIn("close the app", help_text.lower())
