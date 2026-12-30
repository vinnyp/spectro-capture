"""Synthetic nm evidence exercises library and packaged-product scans."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]


class BinaryChecks(unittest.TestCase):
    def invoke(self, script, *args, symbols="", status=0):
        with tempfile.TemporaryDirectory() as temp:
            nm = Path(temp) / "xcrun"
            nm.write_text("#!/usr/bin/env python3\nimport os, sys\nsys.exit(3) if '--no-llvm-bc' not in sys.argv else None\nprint(os.environ['SYMBOLS'])\nsys.exit(int(os.environ['NM_STATUS']))\n")
            nm.chmod(0o755)
            env = dict(os.environ, PATH=temp + os.pathsep + os.environ["PATH"],
                       SYMBOLS=symbols, NM_STATUS=str(status))
            return subprocess.run([sys.executable, str(SCRIPTS / script), *args],
                                  env=env, capture_output=True, text=True)

    def test_core_variants(self):
        for symbol in ("spectro_test_controls_marker", "TestClock", "ClockTask", "run_device_conformance", "with_test_clock",
                       "_$s15NixUniversalSDK10DeviceScanC", "$s9NixDevice0aB0C", "_OBJC_CLASS_$_NixSensor"):
            with self.subTest(symbol=symbol):
                self.assertNotEqual(self.invoke("check-core-library", "shipping", "fixture.a", symbols=symbol).returncode, 0)
        self.assertEqual(self.invoke("check-core-library", "shipping", "fixture.a", symbols="_unix Phoenix").returncode, 0)
        self.assertNotEqual(self.invoke("check-core-library", "test-controls", "fixture.a").returncode, 0)
        self.assertEqual(self.invoke("check-core-library", "test-controls", "fixture.a", symbols="_spectro_test_controls_marker").returncode, 0)
        self.assertNotEqual(self.invoke("check-core-library", "shipping", "fixture.a", status=2).returncode, 0)

    def test_packaged_binaries(self):
        with tempfile.TemporaryDirectory() as temp:
            binary = Path(temp) / "ordinary-name"
            binary.write_bytes(b"\xcf\xfa\xed\xfe" + b"fixture")
            for symbol, expected in (
                ("_unix Phoenix", 0), ("t _unixDeviceCharacteristics", 0), ("unixDeviceCharacteristics", 0),
                ("$s9NixDevice0aB0C", 1), ("_MenuNixDevice", 1), ("_unixDevice _nixDevice", 1),
                ("_wrap_unixNixDevice", 1), ("_nixuniversal_scan", 1),
                # Our own sample list belongs in the test host; only the Release check forbids it.
                ("_$s14SpectroCapture10SampleListO", 0),
            ):
                result = self.invoke("check-vendor-symbols", temp, symbols=symbol)
                self.assertEqual(result.returncode, expected, result.stderr)
            self.assertNotEqual(self.invoke("check-vendor-symbols", temp, status=2).returncode, 0)
