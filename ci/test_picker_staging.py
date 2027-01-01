"""Run the picker tests' archive placement against a folder that already holds other files."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PickerStagingTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = (ROOT / "unipadUITests/UITestSupport.swift").read_text()
        start = source.index("    static let pickerArchiveRecordName")
        end = source.index("    private static let fullPickerBar", start)
        program = "import CryptoKit\nimport Foundation\nenum Support {\n" + source[start:end] + r"""}
do {
    try Support.placePickerArchive(URL(fileURLWithPath: CommandLine.arguments[1]),
                                   in: URL(fileURLWithPath: CommandLine.arguments[2]))
} catch {
    print("placement failed: \(error)")
    exit(1)
}
"""
        scratch = os.environ.get("UNIPAD_TEST_TMPDIR") or os.environ.get("RUNNER_TEMP")
        cls.build = tempfile.TemporaryDirectory(dir=scratch)
        path = Path(cls.build.name)
        (path / "place.swift").write_text(program)
        compiled = subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(path / "place.swift"),
                                   "-o", str(path / "place")], capture_output=True, text=True, timeout=120)
        if compiled.returncode != 0:
            cls.build.cleanup()
            raise AssertionError(compiled.stdout + compiled.stderr)
        cls.binary = path / "place"

    @classmethod
    def tearDownClass(cls):
        cls.build.cleanup()

    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR"))
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.app = self.root / "app"
        self.app.mkdir()
        self.folder = self.root / "storage" / "00-UniPadPickerTests"

    def archive(self, token):
        source = self.app / f"ReleaseFixture-{token}.zip"
        source.write_text(f"archive {token}")
        return source

    def place(self, source):
        return subprocess.run([str(self.binary), str(source), str(self.folder)],
                              capture_output=True, text=True, timeout=30)

    def tree(self):
        return sorted(str(path.relative_to(self.folder)) for path in self.folder.rglob("*"))

    @staticmethod
    def entry(path, name=None):
        return f"{hashlib.sha256(path.read_bytes()).hexdigest()} {name or path.name}\n"

    def record(self):
        return (self.folder / ".unipad-picker-tests").read_text()

    def test_existing_files_and_folders_are_kept_and_only_the_earlier_test_archive_goes(self):
        self.folder.mkdir(parents=True)
        (self.folder / "Faded.zip").write_text("user file")
        (self.folder / "Songs").mkdir()
        (self.folder / "Songs" / "song.zip").write_text("user file in a folder")
        # The same name pattern without a record of it is not the tests' file.
        (self.folder / "ReleaseFixture-kept.zip").write_text("not placed by the tests")

        first = self.place(self.archive("first"))
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "Faded.zip", "ReleaseFixture-first.zip",
                                       "ReleaseFixture-kept.zip", "Songs", "Songs/song.zip"])

        second = self.place(self.archive("second"))
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "Faded.zip", "ReleaseFixture-kept.zip",
                                       "ReleaseFixture-second.zip", "Songs", "Songs/song.zip"])
        self.assertEqual((self.folder / "ReleaseFixture-second.zip").read_text(), "archive second")
        self.assertEqual(self.record(), self.entry(self.folder / "ReleaseFixture-second.zip"))
        self.assertEqual((self.folder / "Faded.zip").read_text(), "user file")
        self.assertEqual((self.folder / "Songs" / "song.zip").read_text(), "user file in a folder")

    def test_a_missing_folder_is_created_with_only_the_archive(self):
        placed = self.place(self.archive("new"))
        self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "ReleaseFixture-new.zip"])

    def test_a_record_entry_that_is_a_folder_is_not_removed(self):
        (self.folder / "ReleaseFixture-dir.zip").mkdir(parents=True)
        (self.folder / "ReleaseFixture-dir.zip" / "inside.txt").write_text("kept")
        (self.folder / ".unipad-picker-tests").write_text(f"{'0' * 64} ReleaseFixture-dir.zip\n")

        placed = self.place(self.archive("next"))
        self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "ReleaseFixture-dir.zip",
                                       "ReleaseFixture-dir.zip/inside.txt", "ReleaseFixture-next.zip"])

    def test_a_file_at_the_record_path_the_tests_did_not_write_is_kept_and_nothing_is_touched(self):
        outside = self.root / "storage" / "ReleaseFixture-outside.zip"
        recorded = self.folder / "ReleaseFixture-recorded.zip"
        cases = {
            "unrelated text": lambda: b"personal note: keep this file\n",
            "invalid UTF-8": lambda: bytes([255, 254, 253, 0]),
            "an empty file": lambda: b"",
            # Even with the right contents, an entry outside the archive pattern or folder
            # makes the whole file someone else's, and the archive it names stays too.
            "a path entry": lambda: self.entry(outside, "ReleaseFixture-/../ReleaseFixture-outside.zip").encode(),
            "an entry for another name": lambda: self.entry(self.folder / "Faded.zip").encode(),
            "a test entry beside other text": lambda: (self.entry(recorded) + "my notes\n").encode(),
            "upper-case contents": lambda: self.entry(recorded).upper().replace("RELEASEFIXTURE-RECORDED.ZIP",
                                                                                 "ReleaseFixture-recorded.zip").encode(),
        }
        for how, content in cases.items():
            with self.subTest(how):
                if self.folder.parent.exists():
                    shutil.rmtree(self.folder.parent)
                self.folder.mkdir(parents=True)
                outside.write_text("kept")
                (self.folder / "Faded.zip").write_text("user file")
                recorded.write_text("archive recorded")
                record = self.folder / ".unipad-picker-tests"
                record.write_bytes(content())
                before = record.read_bytes()

                placed = self.place(self.archive("next"))
                self.assertEqual(placed.returncode, 1, placed.stdout + placed.stderr)
                self.assertIn("placement failed", placed.stdout)
                self.assertIn("not a record these tests wrote", placed.stdout)
                self.assertEqual(record.read_bytes(), before)
                self.assertEqual(self.tree(), [".unipad-picker-tests", "Faded.zip", "ReleaseFixture-recorded.zip"])
                self.assertEqual(recorded.read_text(), "archive recorded")
                self.assertEqual(outside.read_text(), "kept")

    def test_a_record_path_that_is_unreadable_a_folder_or_a_link_is_kept(self):
        for how in ("an unreadable file", "a folder", "a link to a user file"):
            with self.subTest(how):
                if self.folder.parent.exists():
                    shutil.rmtree(self.folder.parent)
                self.folder.mkdir(parents=True)
                user = self.folder / "notes.txt"
                user.write_text("user file")
                record = self.folder / ".unipad-picker-tests"
                if how == "an unreadable file":
                    record.write_text("ReleaseFixture-old.zip\n")
                    record.chmod(0)
                    self.addCleanup(record.chmod, 0o644)
                elif how == "a folder":
                    record.mkdir()
                    (record / "inside.txt").write_text("kept")
                else:
                    record.symlink_to(user.name)

                placed = self.place(self.archive("next"))
                self.assertEqual(placed.returncode, 1, placed.stdout + placed.stderr)
                self.assertIn("not a record these tests wrote", placed.stdout)
                self.assertNotIn("ReleaseFixture-next.zip", self.tree())
                self.assertEqual(user.read_text(), "user file")
                if how == "an unreadable file":
                    record.chmod(0o644)
                    self.assertEqual(record.read_text(), "ReleaseFixture-old.zip\n")
                elif how == "a folder":
                    self.assertEqual((record / "inside.txt").read_text(), "kept")
                else:
                    self.assertTrue(record.is_symlink())
                    self.assertEqual(os.readlink(record), user.name)

    def test_a_file_already_named_like_the_archive_is_neither_replaced_nor_recorded(self):
        self.folder.mkdir(parents=True)
        (self.folder / "ReleaseFixture-same.zip").write_text("someone else's file")

        placed = self.place(self.archive("same"))
        self.assertEqual(placed.returncode, 1, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), ["ReleaseFixture-same.zip"])
        self.assertEqual((self.folder / "ReleaseFixture-same.zip").read_text(), "someone else's file")

        later = self.place(self.archive("later"))
        self.assertEqual(later.returncode, 0, later.stdout + later.stderr)
        self.assertIn("ReleaseFixture-same.zip", self.tree())

    def test_a_file_put_in_place_of_an_earlier_archive_is_kept(self):
        for how in ("a new file", "the same file overwritten"):
            with self.subTest(how):
                if self.folder.exists():
                    shutil.rmtree(self.folder)
                first = self.place(self.archive("original"))
                self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
                earlier = self.folder / "ReleaseFixture-original.zip"
                if how == "a new file":
                    earlier.unlink()
                earlier.write_text("unrelated replacement file")

                placed = self.place(self.archive("next"))
                self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
                self.assertEqual(self.tree(), [".unipad-picker-tests", "ReleaseFixture-next.zip",
                                               "ReleaseFixture-original.zip"])
                self.assertEqual(earlier.read_text(), "unrelated replacement file")
                self.assertEqual(self.record(), self.entry(self.folder / "ReleaseFixture-next.zip"))

    def test_a_failed_copy_leaves_no_record_for_a_file_that_takes_its_place(self):
        self.folder.mkdir(parents=True)
        (self.folder / "Faded.zip").write_text("user file")
        missing = self.app / "ReleaseFixture-failed.zip"

        failed = self.place(missing)
        self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
        self.assertIn("placement failed", failed.stdout)
        self.assertIn("ReleaseFixture-failed.zip", failed.stdout)
        after_failure = self.tree()

        (self.folder / "ReleaseFixture-failed.zip").write_text("unrelated replacement file")
        placed = self.place(self.archive("next"))
        self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "Faded.zip", "ReleaseFixture-failed.zip",
                                       "ReleaseFixture-next.zip"])
        self.assertEqual((self.folder / "ReleaseFixture-failed.zip").read_text(), "unrelated replacement file")
        self.assertEqual((self.folder / "Faded.zip").read_text(), "user file")
        self.assertEqual(after_failure, ["Faded.zip"], "a failed copy must leave no record")

    def test_a_failed_copy_after_a_recorded_archive_leaves_no_record_of_the_removed_archive(self):
        # The earlier archive is removed before the copy fails. A file that takes its name
        # afterwards, even one with the very same bytes, is not the tests' file.
        for how in ("a missing source", "a user file already named like the next archive"):
            for contents in ("the same bytes", "other bytes"):
                with self.subTest(how=how, contents=contents):
                    if self.folder.parent.exists():
                        shutil.rmtree(self.folder.parent)
                    self.folder.mkdir(parents=True)
                    (self.folder / "Faded.zip").write_text("user file")
                    original = self.archive("original")
                    prepared = self.place(original)
                    self.assertEqual(prepared.returncode, 0, prepared.stdout + prepared.stderr)
                    earlier = self.folder / original.name
                    self.assertEqual(self.record(), self.entry(earlier))

                    if how == "a missing source":
                        failed = self.place(self.app / "ReleaseFixture-missing.zip")
                        expected = ["Faded.zip"]
                    else:
                        (self.folder / "ReleaseFixture-taken.zip").write_text("someone else's file")
                        failed = self.place(self.archive("taken"))
                        expected = ["Faded.zip", "ReleaseFixture-taken.zip"]
                    self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
                    self.assertIn("placement failed", failed.stdout)
                    self.assertIn("ReleaseFixture-missing.zip" if how == "a missing source"
                                  else "ReleaseFixture-taken.zip", failed.stdout)
                    self.assertEqual(self.tree(), expected, "the removed archive must leave no record")

                    earlier.write_bytes(original.read_bytes() if contents == "the same bytes"
                                        else b"unrelated replacement file")
                    kept = earlier.read_bytes()
                    placed = self.place(self.archive("next"))
                    self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
                    self.assertEqual(self.tree(), sorted(expected + [".unipad-picker-tests", earlier.name,
                                                                     "ReleaseFixture-next.zip"]))
                    self.assertEqual(earlier.read_bytes(), kept)
                    self.assertEqual((self.folder / "Faded.zip").read_text(), "user file")
                    self.assertEqual(self.record(), self.entry(self.folder / "ReleaseFixture-next.zip"))

    def test_a_record_entry_without_contents_keeps_its_file(self):
        # Records written before contents were recorded name only the file.
        self.folder.mkdir(parents=True)
        (self.folder / "ReleaseFixture-old.zip").write_text("archive old")
        (self.folder / ".unipad-picker-tests").write_text("ReleaseFixture-old.zip\n")

        placed = self.place(self.archive("next"))
        self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "ReleaseFixture-next.zip", "ReleaseFixture-old.zip"])
        self.assertEqual((self.folder / "ReleaseFixture-old.zip").read_text(), "archive old")
        self.assertEqual(self.record(), self.entry(self.folder / "ReleaseFixture-next.zip"))


if __name__ == "__main__":
    unittest.main()
