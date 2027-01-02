"""Captured runner summaries must prove that the requested suites executed."""
from pathlib import Path
import subprocess
import sys
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "run-tests-counted"
XCTEST = "Executed 3 tests, with 0 failures (0 unexpected) in 0.01 seconds"
SWIFT = "✔ Test run with 7 tests in 2 suites passed after 0.01 seconds."


class CountedTests(unittest.TestCase):
    def run_output(self, mode, text, status=0):
        result = subprocess.run([sys.executable, str(SCRIPT), mode, "--", sys.executable,
                                 "-c", "import sys; print(sys.argv[1]); sys.exit(int(sys.argv[2]))",
                                 text, str(status)], capture_output=True, text=True)
        self.assertIn(text, result.stdout)
        return result.returncode

    def test_summaries(self):
        self.assertEqual(self.run_output("xctest", XCTEST), 0)
        self.assertEqual(self.run_output("swift", XCTEST + "\n" + SWIFT), 0)
        for mode, text in (("xctest", "Executed 0 tests, with 0 failures"),
                           ("swift", XCTEST), ("swift", SWIFT),
                           ("swift", XCTEST + "\n✔ Test run with 0 tests passed after 0.01 seconds."),
                           ("swift", XCTEST + "\nTest run with 2 tests failed"),
                           ("xctest", "Executed 3 tests, with 1 failures")):
            self.assertNotEqual(self.run_output(mode, text), 0)
        self.assertEqual(self.run_output("swift", XCTEST + "\n" + SWIFT, 42), 42)

    def test_a_swift_run_that_never_finishes_fails(self):
        whole = XCTEST + "\n\u25c7 Test run started.\n" + SWIFT
        self.assertEqual(self.run_output("swift", whole), 0)
        self.assertNotEqual(self.run_output("swift", whole + "\n\u25c7 Test run started."), 0)

    def test_failed_run_overrides_a_passing_summary(self):
        text = XCTEST + "\n" + SWIFT + "\nTest run with 2 tests failed after 1 second."
        self.assertNotEqual(self.run_output("swift", text), 0)

    def test_rust_summaries(self):
        self.assertEqual(self.run_output("rust", "test result: ok. 3 passed; 0 failed; 0 ignored"), 0)
        self.assertNotEqual(self.run_output("rust", "test result: ok. 0 passed; 0 failed"), 0)
        self.assertNotEqual(self.run_output("rust", "no executables"), 0)
