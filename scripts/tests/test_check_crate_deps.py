"""Mutation tests for the architecture guard, using real Cargo metadata."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
CHECK = ROOT / "scripts/check-crate-deps"


class CrateDependencyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="spectro-deps-")
        self.addCleanup(self.temp.cleanup)
        self.core = Path(self.temp.name) / "core"
        shutil.copytree(
            ROOT / "core", self.core,
            ignore=shutil.ignore_patterns("target", "Cargo.lock"),
        )

    def run_check(self, message=None):
        result = subprocess.run(
            [str(CHECK), "--core-dir", str(self.core)],
            cwd=self.temp.name, capture_output=True, text=True, timeout=10,
        )
        if message is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn(message, result.stderr)

    def append(self, relative, text):
        with (self.core / relative).open("a") as file:
            file.write(text)

    def add_to_section(self, relative, section, line):
        # TOML allows a section once, and the real manifest may already have it.
        path = self.core / relative
        text = path.read_text()
        header = f"[{section}]\n"
        path.write_text(text.replace(header, header + line, 1) if header in text
                        else f"{text}\n{header}{line}")

    def dependency(self, dependency, kind="dependencies", renamed=False):
        # Local stand-ins keep metadata tests offline, even for banned packages.
        stub = Path(self.temp.name) / dependency
        (stub / "src").mkdir(parents=True)
        (stub / "src/lib.rs").write_text("")
        (stub / "Cargo.toml").write_text(
            f'[package]\nname = "{dependency}"\nversion = "0.1.0"\n'
        )
        key = "alias" if renamed else dependency
        self.add_to_section(
            "spectro-color/Cargo.toml", kind,
            f'{key} = {{ package = "{dependency}", path = "{stub}" }}\n',
        )

    def test_clean_workspace_from_another_directory(self):
        self.run_check()

    def test_project_dependency_in_every_kind(self):
        for kind in ("dependencies", "build-dependencies", "dev-dependencies",
                     "target.'cfg(unix)'.dependencies"):
            with self.subTest(kind=kind):
                manifest = self.core / "spectro-color/Cargo.toml"
                original = manifest.read_text()
                self.add_to_section(
                    "spectro-color/Cargo.toml", kind,
                    f'renamed = {{ package = "spectro-store", path = "../spectro-store" }}\n',
                )
                self.run_check("forbidden project dependency spectro-store")
                manifest.write_text(original)

    def test_unlisted_workspace_crate(self):
        crate = self.core / "unlisted"
        (crate / "src").mkdir(parents=True)
        (crate / "src/lib.rs").write_text("#![forbid(unsafe_code)]")
        (crate / "Cargo.toml").write_text('[package]\nname = "unlisted"\nversion = "0.1.0"\n')
        manifest = self.core / "Cargo.toml"
        manifest.write_text(manifest.read_text().replace('members = [', 'members = ["unlisted",'))
        self.run_check("unlisted workspace crate: unlisted")

    def test_restricted_dependencies(self):
        for dependency in ("uniffi", "rusqlite", "libsqlite3-sys", "csv", "tokio"):
            with self.subTest(dependency=dependency):
                manifest = self.core / "spectro-color/Cargo.toml"
                original = manifest.read_text()
                self.dependency(dependency, renamed=True)
                self.run_check(f"forbidden dependency {dependency}")
                manifest.write_text(original)

    def test_missing_unsafe_attribute(self):
        path = self.core / "spectro-color/src/lib.rs"
        path.write_text('// #![forbid(unsafe_code)]\nconst TEXT: &str = "#![forbid(unsafe_code)]";')
        self.run_check("missing #![forbid(unsafe_code)]")

    def test_sql_violations_in_rust_and_sql(self):
        cases = {
            "OR REPLACE": "iNsErT\n  Or   RePlAcE INTO items VALUES (1)",
            "UPDATE OR REPLACE": "UPDATE/* gap */ OR -- gap\n REPLACE items SET code=1",
            "REPLACE INTO": "replace\n into items VALUES (1)",
            "ANALYZE statement": "analyze\n main;",
            "PRAGMA optimize": "pragma\n main . optimize;",
        }
        for extension in ("rs", "sql"):
            for message, sql in cases.items():
                with self.subTest(extension=extension, message=message):
                    path = self.core / f"spectro-store/src/planted.{extension}"
                    path.write_text(f'const SQL: &str = r##"{sql}"##;' if extension == "rs" else sql)
                    label = "OR REPLACE" if message == "UPDATE OR REPLACE" else message
                    self.run_check(f"forbidden SQL: {label}")
                    path.unlink()

    def test_rust_comments_and_target_are_ignored(self):
        self.append(
            "spectro-store/src/lib.rs",
            '\n// INSERT OR REPLACE, ANALYZE, PRAGMA optimize\n'
            '/* REPLACE INTO /* ANALYZE */ PRAGMA optimize */\n'
            'const URL: &str = "https://example.invalid";\n',
        )
        target = self.core / "target"
        target.mkdir()
        (target / "generated.sql").write_text("ANALYZE;")
        self.run_check()

    def test_comment_markers_inside_strings_do_not_hide_sql(self):
        self.append(
            "spectro-store/src/lib.rs",
            '\nconst SQL: &str = "/* marker */ INSERT OR REPLACE INTO items VALUES (1)";',
        )
        self.run_check("forbidden SQL: OR REPLACE")

    def test_sql_comments_do_not_trip_and_do_not_hide_tokens(self):
        path = self.core / "spectro-store/src/comments.sql"
        path.write_text("-- OR REPLACE and ANALYZE\n/* REPLACE INTO */ SELECT 'PRAGMA optimize';")
        self.run_check()
        path.write_text("UPDATE/* gap */OR-- gap\nREPLACE items SET x=1;")
        self.run_check("forbidden SQL: OR REPLACE")

    def test_feature_controls_are_opt_in_and_forwarded(self):
        for features in ([], ["--features", "spectro-ffi/test-controls"]):
            result = subprocess.run(
                ["cargo", "metadata", "--format-version", "1", *features],
                cwd=self.core, capture_output=True, text=True, check=True, timeout=10,
            )
            metadata = json.loads(result.stdout)
            packages = {p["id"]: p["name"] for p in metadata["packages"]}
            for node in metadata["resolve"]["nodes"]:
                if packages[node["id"]] in {
                    "spectro-ffi", "spectro-engine", "spectro-store", "spectro-device-sim",
                }:
                    self.assertEqual("test-controls" in node["features"], bool(features))


if __name__ == "__main__":
    unittest.main()
