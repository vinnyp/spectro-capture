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
            latency=dict(percentile95MS=110, maximumMS=140), limit="p95 <= 100 ms", met=False)}))
        self.assertIn("| selectOne | 110 | 140 | p95 <= 100 ms | missed |", text)
        self.assertIn("Overall: incomplete (timeout)", text)

    def test_empty_and_complete_results(self):
        self.assertIn("No figures measured", self.summarize(dict(measurementError="no window")))
        text = self.summarize(dict(mainThreadLimitMet=True, longestMainThreadBlockMS=12, figures={
            "sort": dict(latency=dict(percentile95MS=20, maximumMS=30), limit="p95 <= 100 ms", met=True)}))
        self.assertIn("Overall: met", text)
        self.assertIn("| Main thread | — | 12 | maximum < 1000 ms | met |", text)
