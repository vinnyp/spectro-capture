"""Release inspection must reject contaminated binaries and mismatched platform metadata."""
import importlib.machinery
import importlib.util
from pathlib import Path
import plistlib
import re
import tempfile
import sys
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "check-release-app"
loader = importlib.machinery.SourceFileLoader("release_check", str(SCRIPT))
spec = importlib.util.spec_from_loader(loader.name, loader)
checker = importlib.util.module_from_spec(spec)
sys.path.insert(0, str(SCRIPT.parent))
loader.exec_module(checker)


class ReleaseAppTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = Path(self.temp.name) / "SpectroCapture.app"
        executable = self.app / "Contents/MacOS/SpectroCapture"
        executable.parent.mkdir(parents=True)
        executable.write_bytes(b'\xcf\xfa\xed\xfe' + b'synthetic test fixture')
        self.info = {"CFBundleIdentifier": "org.spectrocapture.app", "CFBundleExecutable": "SpectroCapture",
                     "NSBluetoothAlwaysUsageDescription": checker.BLUETOOTH, "LSMinimumSystemVersion": "15.0"}
        self.archs = "arm64"
        self.minos = "15.0"
        self.symbols = "_uniffi_spectro_ffi_fn_func_core_version"

    def check(self):
        with (self.app / "Contents/Info.plist").open("wb") as file:
            plistlib.dump(self.info, file)
        def output(*args):
            if "lipo" in args:
                return self.archs
            if "-l" in args:
                return f"cmd LC_BUILD_VERSION\nplatform 1\nminos {self.minos}\nsdk 27.3\n"
            return self.symbols
        with patch.object(checker, "output", side_effect=output):
            return checker.check(self.app)

    def test_guided_run_marker_fails(self):
        source = SCRIPT.parent.parent / "apple/SpectroKit/Sources/SpectroUI/Temporary/InteractionRecorder.swift"
        marker = re.search(r'static let marker = "([^"]+)"', source.read_text())[1]
        self.symbols = marker
        self.assertTrue(any(marker in e for e in self.check()))

    def test_clean_app_passes(self):
        self.assertEqual(self.check(), [])

    def test_test_controls_marker_fails(self):
        self.symbols += "\n_uniffi_spectro_ffi_fn_func_spectro_test_controls_marker"
        self.assertTrue(any("spectro_test_controls_marker" in e for e in self.check()))

    def test_sample_list_symbol_or_marker_fails(self):
        for symbol in ("_$s14SpectroCapture10SampleListO", "spectro_sample_list_marker"):
            with self.subTest(symbol=symbol):
                self.symbols = symbol
                self.assertTrue(any("forbidden symbol" in e for e in self.check()))

    def test_sample_list_developer_name_fails_even_without_symbols(self):
        self.symbols = "Practice drawer (developer)"
        self.assertTrue(any("forbidden symbol or string" in e for e in self.check()))

    def test_sample_list_source_in_bundle_fails(self):
        source = self.app / "Contents/Resources/Debug/SampleList.swift"
        source.parent.mkdir(parents=True)
        source.write_text("synthetic sample list fixture")
        self.assertTrue(any("forbidden app content" in e for e in self.check()))

    def test_testing_module_and_vendor_symbol_fail(self):
        for symbol in ("_$s18SystemSeamsTesting", "_NixSensorSDK_initialize", "_$s15NixUniversalSDK10DeviceScanC", "$s9NixDevice0aB0C", "_OBJC_CLASS_$_NixSensor"):
            with self.subTest(symbol=symbol):
                self.symbols = symbol
                self.assertTrue(any("forbidden symbol" in e for e in self.check()))

    def test_ordinary_words_pass(self):
        self.symbols = "_unix Phoenix phoenix"
        self.assertEqual(self.check(), [])

    def test_only_the_approved_vendor_app_name_passes(self):
        self.symbols = "From Nix Toolkit\nimported from Nix Toolkit\n"
        self.assertEqual(self.check(), [])
        for text in ("Nix", "Nix Sensor", "NixToolkit", "_NixToolkit_init", "Nix Toolkits", "From Nix Toolkit\nNixUniversalSDK"):
            with self.subTest(text=text):
                self.symbols = text
                self.assertTrue(self.check())

    def test_embedded_vendor_framework_fails(self):
        (self.app / "Contents/Frameworks/NixSensorSDK.framework").mkdir(parents=True)
        self.assertTrue(any("forbidden app content" in e for e in self.check()))

    def test_bluetooth_and_both_deployment_targets_are_checked(self):
        self.info.pop("NSBluetoothAlwaysUsageDescription")
        self.info["LSMinimumSystemVersion"] = "16.0"
        self.minos = "16.0"
        errors = self.check()
        self.assertTrue(any("Bluetooth" in e for e in errors))
        self.assertTrue(any("minimum macOS" in e for e in errors))
        self.assertTrue(any("Mach-O deployment" in e for e in errors))

    def test_universal_binary_fails(self):
        self.archs = "x86_64 arm64"
        self.assertTrue(any("non-arm64" in e for e in self.check()))


if __name__ == "__main__":
    unittest.main()
