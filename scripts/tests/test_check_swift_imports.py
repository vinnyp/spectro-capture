"""Plant violations in disposable source trees, including the indirect-import gap."""
import importlib.machinery
import importlib.util
from pathlib import Path
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "check-swift-imports"
loader = importlib.machinery.SourceFileLoader("swift_import_check", str(SCRIPT))
spec = importlib.util.spec_from_loader(loader.name, loader)
checker = importlib.util.module_from_spec(spec)
loader.exec_module(checker)


class SwiftImportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        project = self.root / "apple/SpectroCapture.xcodeproj"
        project.mkdir(parents=True)
        # Exercise the actual project dependency graph, without invoking Swift on Linux.
        (project / "project.pbxproj").write_text(
            (SCRIPT.parent.parent / "apple/SpectroCapture.xcodeproj/project.pbxproj").read_text())
        self.description = {"targets": [
            {"name": name, "type": "binary" if name == "SpectroBindingsFFI" else "test" if name.endswith("Tests") else "regular",
             "dependencies": [{"byName": [d, None]} for d in deps]}
            for name, deps in checker.PACKAGE_DEPS.items()
        ]}

    def plant(self, target, text):
        base = self.root / "apple/SpectroKit" / ("Tests" if target.endswith("Tests") else "Sources") / target
        base.mkdir(parents=True, exist_ok=True)
        (base / "Planted.swift").write_text(text)

    def check(self):
        return checker.check(self.root, self.description)

    def test_approved_imports_pass(self):
        self.plant("SpectroUI", "import SwiftUI\nimport SpectroCore\nimport SystemSeams\n")
        self.assertEqual(self.check(), [])

    def test_ui_coretext_and_test_target_pass(self):
        self.plant("SpectroUI", "import CoreText\n")
        self.plant("SpectroUITests", "import SpectroUI\nimport Testing\n")
        self.assertEqual(self.check(), [])

    def test_direct_undeclared_import_fails(self):
        self.plant("SystemSeams", "import SpectroUI\n")
        self.assertTrue(any("DIRECT" in e and "SpectroUI" in e for e in self.check()))

    def test_indirect_undeclared_import_fails(self):
        # SpectroUI -> SpectroCore -> SpectroBindingsFFI does not authorize this import.
        self.plant("SpectroUI", "@_implementationOnly import SpectroBindingsFFI\n")
        self.assertTrue(any("DIRECT" in e and "SpectroBindingsFFI" in e for e in self.check()))

    def test_handwritten_unchecked_sendable_fails(self):
        self.plant("SystemSeams", "final class Racy: @unchecked Sendable {}\n")
        self.assertTrue(any("@unchecked Sendable" in e for e in self.check()))

    def test_adding_dependency_does_not_authorize_import(self):
        next(t for t in self.description["targets"] if t["name"] == "SystemSeams")["dependencies"] = [{"byName": ["SpectroCore", None]}]
        self.assertTrue(any("violate ADR" in e for e in self.check()))

    def test_vendor_import_fails(self):
        self.plant("SpectroCore", "import NixSensorSDK\n")
        self.assertTrue(any("vendor SDK" in e for e in self.check()))

    def test_comments_and_literals_are_not_imports(self):
        self.plant("SystemSeams", '/* outer /* import Bogus */ comment */\n// @unchecked Sendable\nlet label = "import Bogus"\n')
        self.assertEqual(self.check(), [])

    def test_swift_spellings(self):
        for text in ('@unchecked Swift.Sendable', '@ unchecked  Swift . Sendable'):
            with self.subTest(text=text):
                self.plant("SystemSeams", "class Racy: " + text + " {}")
                self.assertTrue(any("@unchecked Sendable" in e for e in self.check()))
        for prefix in ("", "public ", "internal ", "package ", "@testable ", "@preconcurrency "):
            for module in ("SpectroUI", "`SpectroUI`"):
                with self.subTest(prefix=prefix, module=module):
                    self.plant("SystemSeams", prefix + "import " + module)
                    self.assertTrue(any("DIRECT" in e for e in self.check()))

    def test_raw_and_escaped_literals(self):
        for hashes in ("#", "##", "#####"):
            for quote in ('"', '"""'):
                body = '" import Bogus " @unchecked Sendable'
                if quote == '"""':
                    body = "\n" + body + "\n"
                text = 'let s = ' + hashes + quote + body + quote + hashes
                self.plant("SystemSeams", text + "\nimport Foundation")
                self.assertEqual(self.check(), [])
                self.plant("SystemSeams", text + "\nimport SpectroUI")
                self.assertTrue(any("DIRECT" in e for e in self.check()))
        self.plant("SystemSeams", r'let s = "escaped \" import Bogus"'+ "\nimport Foundation")
        self.assertEqual(self.check(), [])

    def test_interpolations_are_literal_contents(self):
        for hashes in ("", "#", "###"):
            text = ('let s = ' + hashes + '"' + '\\' + hashes
                    + '(lookup("import Bogus", nested(1)))"'
                    + hashes + "\nimport Foundation")
            self.plant("SystemSeams", text)
            self.assertEqual(self.check(), [])

    def test_app_import_is_checked(self):
        path = self.root / "apple/SpectroCapture"
        path.mkdir(parents=True)
        (path / "Planted.swift").write_text("import SystemSeamsTesting\n")
        self.assertTrue(any("DIRECT" in e and "SystemSeamsTesting" in e for e in self.check()))


if __name__ == "__main__":
    unittest.main()
