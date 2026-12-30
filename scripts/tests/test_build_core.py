"""Build failures must preserve the last complete core and binding pair."""
import importlib.machinery
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "build-core"
loader = importlib.machinery.SourceFileLoader("build_core", str(SCRIPT))
spec = importlib.util.spec_from_loader(loader.name, loader)
builder = importlib.util.module_from_spec(spec)
loader.exec_module(builder)


class BuildCoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        package = self.root / "apple/SpectroKit"
        self.previous = package / ".core-builds/previous"
        self.previous.mkdir(parents=True)
        (self.previous / "variant").write_text("shipping\n")
        self.pointer = package / "Generated"
        self.pointer.symlink_to(".core-builds/previous")
        (self.root / "core").mkdir()
        self.addCleanup(patch.stopall)
        patch.object(builder, "__file__", str(self.root / "scripts/build-core")).start()
        patch.object(sys, "argv", [str(SCRIPT), "test-controls"]).start()

    def test_failed_cargo_build_keeps_previous_generation(self):
        def run(args, **kwargs):
            if args[0] == "cargo":
                raise subprocess.CalledProcessError(42, args)
            return subprocess.CompletedProcess(args, 0)
        with patch.object(builder.subprocess, "run", side_effect=run):
            with self.assertRaises(subprocess.CalledProcessError):
                builder.main()
        self.assertEqual(self.pointer.resolve(), self.previous)
        self.assertEqual((self.pointer / "variant").read_text(), "shipping\n")
        self.assertEqual(list(self.previous.parent.iterdir()), [self.previous])

    def test_failed_generation_keeps_previous_generation(self):
        def run(args, **kwargs):
            if "spectro-bindgen" in args:
                raise subprocess.CalledProcessError(42, args)
            return subprocess.CompletedProcess(args, 0)
        with patch.object(builder.subprocess, "run", side_effect=run):
            with self.assertRaises(subprocess.CalledProcessError):
                builder.main()
        self.assertEqual(self.pointer.resolve(), self.previous)
        self.assertEqual(list(self.previous.parent.iterdir()), [self.previous])

    def fake_run(self, args, **kwargs):
        if args[:2] == ("cargo", "build"):
            library = self.root / "core/target/aarch64-apple-darwin/release/libspectro_ffi.a"
            library.parent.mkdir(parents=True, exist_ok=True)
            library.write_bytes(b"test-controls" if "test-controls" in args else b"shipping")
        if "spectro-bindgen" in args:
            self.assertIn("--module-name", args)
            self.assertNotIn("--xcframework", args)
            destination = Path(args[-1])
            (destination / "SpectroBindings.swift").write_text("// synthetic binding")
            (destination / "SpectroBindingsFFI.h").write_text("// synthetic header")
            (destination / "module.modulemap").write_text("module SpectroBindingsFFI {}")
        return subprocess.CompletedProcess(args, 0)

    def test_closed_output_keeps_published_generation(self):
        with patch.dict(builder.os.environ, {"CARGO_TARGET_DIR": str(self.root / "core/target")}), patch.object(builder.subprocess, "run", side_effect=self.fake_run), patch("builtins.print", side_effect=BrokenPipeError):
            with self.assertRaises(BrokenPipeError):
                builder.main()
        self.assertTrue(self.pointer.is_dir())
        self.assertTrue((self.pointer / "SpectroFFI.xcframework/macos-arm64/libspectro_ffi.a").is_file())

    def test_variant_switch_publishes_matching_source_and_library(self):
        with patch.dict(builder.os.environ, {"CARGO_TARGET_DIR": str(self.root / "core/target")}), patch.object(builder.subprocess, "run", side_effect=self.fake_run):
            for variant in ("shipping", "test-controls", "shipping"):
                with self.subTest(variant=variant), patch.object(sys, "argv", [str(SCRIPT), variant]):
                    builder.main()
                    self.assertEqual((self.pointer / "variant").read_text().strip(), variant)
                    library = self.pointer / "SpectroFFI.xcframework/macos-arm64/libspectro_ffi.a"
                    self.assertEqual(library.read_bytes(), variant.encode())
                    support = (self.pointer / "TestSupport/CoreVariant.swift").read_text()
                    self.assertEqual("precondition(spectroTestControlsMarker())" in support, variant == "test-controls")
                    self.assertEqual("preconditionFailure" in support, variant == "shipping")

    def test_missing_full_xcode_has_actionable_message(self):
        with patch.object(builder.subprocess, "run", side_effect=FileNotFoundError):
            with self.assertRaisesRegex(SystemExit, "Full Xcode is required.*DEVELOPER_DIR"):
                builder.main()
        self.assertEqual(self.pointer.resolve(), self.previous)

    def test_missing_and_unknown_variants_are_rejected_before_build(self):
        for args in ([str(SCRIPT)], [str(SCRIPT), "debug"]):
            with self.subTest(args=args), patch.object(sys, "argv", args), patch.object(builder.subprocess, "run") as run:
                with self.assertRaisesRegex(SystemExit, "usage:"):
                    builder.main()
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
