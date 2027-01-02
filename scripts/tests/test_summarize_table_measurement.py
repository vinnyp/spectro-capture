"""CI summaries retain figures even when the harness stops part way."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "summarize-table-measurement"


class TableSummaryTests(unittest.TestCase):
    def summarize(self, data):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "table-measurement.json"
            path.write_text(json.dumps(data))
            result = subprocess.run(["python3", str(SCRIPT), str(path)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_partial_failure_keeps_figures_and_reports_overall_failure(self):
        text = self.summarize(dict(measurementError="timeout", figures={"selectOne": dict(
            status="complete", requiredRepeats=20, latency=dict(count=20, percentile95MS=110, maximumMS=140), limit="p95 <= 100 ms", met=False)}))
        self.assertIn("| selectOne | 20/20 | 110 | 140 | p95 <= 100 ms | missed |", text)
        self.assertIn("Overall: missed; incomplete (timeout)", text)

    def test_empty_and_complete_results(self):
        self.assertIn("No figures measured", self.summarize(dict(measurementError="no window")))
        names = ("searchKeystroke", "filterChange", "sort", "selectOne", "selectRange", "selectAll", "toggleOne", "savedColor", "showCollection", "pagingEveryRow")
        figures = {name: dict(status="complete", requiredRepeats=3 if name == "pagingEveryRow" else 20,
            latency=dict(count=3 if name == "pagingEveryRow" else 20, percentile95MS=20, maximumMS=30), met=True) for name in names}
        text = self.summarize(dict(mainThreadLimitMet=True, longestMainThreadBlockMS=12, figures=figures))
        self.assertIn("Overall: met", text)
        for error in ["stopped", "", None]:
            stopped = self.summarize(dict(mainThreadLimitMet=True, longestMainThreadBlockMS=12,
                                          measurementError=error, figures=figures))
            self.assertIn("maximum < 1000 ms | no verdict |", stopped)
        self.assertIn("| Main thread | — | — | 12 | maximum < 1000 ms | met |", text)
        missed = self.summarize(dict(mainThreadLimitMet=False, longestMainThreadBlockMS=3966, figures=figures))
        self.assertIn("Overall: missed\n", missed)

    def test_timeout_never_passes_partial_samples(self):
        for block, verdict in [(90, "no verdict (timed out)"), (101, "no verdict (timed out)")]:
            text = self.summarize(dict(figures={"sort": dict(status="timedOut", requiredRepeats=20,
                latency=dict(count=3, percentile95MS=20, maximumMS=30), samplesMS=[20]*3,
                waitLongestMainThreadBlockMS=block, limitMS=100, limit="p95 <= 100 ms", met=True)}))
            row = next(line for line in text.splitlines() if line.startswith("| sort |"))
            self.assertIn("3/20", row)
            self.assertIn(verdict, row)
            self.assertNotIn("| met |", row)
            self.assertIn("timed out", text.split("Overall:")[1])

    def test_every_input_and_paging_share_are_visible(self):
        text = self.summarize(dict(figures={"pagingEveryRow": dict(status="complete", requiredRepeats=3,
            latency=dict(count=3, percentile95MS=20, maximumMS=30), missedFrameShare=0.02,
            limit="missed-frame share <= 0.01", met=False)}))
        for name in ("searchKeystroke", "filterChange", "sort", "selectOne", "selectRange", "selectAll", "toggleOne", "savedColor", "showCollection", "pagingEveryRow"):
            self.assertIn(f"| {name} |", text)
        self.assertIn("not measured", text)
        self.assertIn("0.02", next(line for line in text.splitlines() if line.startswith("| pagingEveryRow |")))

    def test_timeout_uses_saved_verdict(self):
        for saved, expected in [(False, "missed"), (None, "no verdict (timed out)")]:
            text = self.summarize(dict(figures={"sort": dict(status="timedOut", met=saved)}))
            row = next(line for line in text.splitlines() if line.startswith("| sort |"))
            self.assertTrue(row.endswith(f"| {expected} |"), row)

    def test_early_stop_cannot_pass_main_thread(self):
        for error in [None, "stopped"]:
            for block, expected in [(12, "no verdict"), (1000, "missed")]:
                text = self.summarize(dict(mainThreadLimitMet=True, longestMainThreadBlockMS=block,
                                           measurementError=error, figures={}))
                row = next(line for line in text.splitlines() if line.startswith("| Main thread |"))
                self.assertTrue(row.endswith(f"| {expected} |"), row)
