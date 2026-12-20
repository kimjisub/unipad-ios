"""Run the picker tests' archive placement against a folder that already holds other files."""
import os
from pathlib import Path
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
        program = "import Foundation\nenum Support {\n" + source[start:end] + r"""}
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
        self.assertEqual((self.folder / "Faded.zip").read_text(), "user file")
        self.assertEqual((self.folder / "Songs" / "song.zip").read_text(), "user file in a folder")

    def test_a_missing_folder_is_created_with_only_the_archive(self):
        placed = self.place(self.archive("new"))
        self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "ReleaseFixture-new.zip"])

    def test_record_entries_that_are_folders_or_paths_are_not_removed(self):
        (self.folder / "ReleaseFixture-dir.zip").mkdir(parents=True)
        (self.folder / "ReleaseFixture-dir.zip" / "inside.txt").write_text("kept")
        outside = self.root / "storage" / "ReleaseFixture-outside.zip"
        outside.write_text("kept")
        (self.folder / ".unipad-picker-tests").write_text(
            "ReleaseFixture-dir.zip\nReleaseFixture-/../ReleaseFixture-outside.zip\nFaded.zip\n")
        (self.folder / "Faded.zip").write_text("user file")

        placed = self.place(self.archive("next"))
        self.assertEqual(placed.returncode, 0, placed.stdout + placed.stderr)
        self.assertEqual(self.tree(), [".unipad-picker-tests", "Faded.zip", "ReleaseFixture-dir.zip",
                                       "ReleaseFixture-dir.zip/inside.txt", "ReleaseFixture-next.zip"])
        self.assertTrue(outside.exists())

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


if __name__ == "__main__":
    unittest.main()
