"""A finished build may replace building only when it is complete and made from this checkout."""
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import finished_build
from finished_build import KINDS, PLANS, RECORD, UnusableBuild, check, make, products_folder

ROOT = Path(__file__).resolve().parents[1]


def write_products(derived, kind, plans=PLANS):
    """What a build leaves behind, as far as the check reads it."""
    settings = KINDS[kind]
    products = products_folder(derived)
    folder = products / (settings["configuration"] + "-iphonesimulator")
    for name, identifier in [("unipad.app", settings["app"]), ("unipadUITests-Runner.app", settings["runner"])]:
        (folder / name).mkdir(parents=True, exist_ok=True)
        (folder / name / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": identifier}))
        (folder / name / "code").write_text("compiled")
    (folder / "unipad.app/PlugIns/unipadTests.xctest").mkdir(parents=True, exist_ok=True)
    for plan in plans:
        (products / f"unipad_{plan}_iphonesimulator1.0-arm64.xctestrun").write_bytes(
            plistlib.dumps({"TestPlan": {"Name": plan}}))


def finished(kind, derived, root=ROOT):
    """Runs the real `make` with a stand-in compiler."""
    def build(command, cwd):
        write_products(Path(command[command.index("-derivedDataPath") + 1]), kind)
        return subprocess.CompletedProcess(command, 0)

    with patch("finished_build.ROOT", root), patch("finished_build.subprocess.run", side_effect=build) as run, \
            patch("finished_build.subprocess.check_output", return_value="Xcode 1\nBuild version 1A1\n"), \
            patch("builtins.print"):
        assert make(kind, derived) == 0
    return run.call_args.args[0]


class FinishedBuildTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR"))
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name)
        self.root = self.folder / "checkout"
        (self.root / "unipad").mkdir(parents=True)
        (self.root / "unipad/App.swift").write_text("one")
        self.derived = self.folder / "dd"

    def check(self, kind="release", plans=PLANS, root=None):
        with patch("finished_build.ROOT", root or self.root):
            return check(kind, self.derived, plans)

    def refused(self, reason, **options):
        with self.assertRaisesRegex(UnusableBuild, reason):
            self.check(**options)

    def test_each_kind_is_accepted_with_a_stable_hash_and_its_settings(self):
        for kind, settings in KINDS.items():
            with self.subTest(kind=kind):
                self.derived = self.folder / kind
                command = finished(kind, self.derived, self.root)
                self.assertEqual(command[command.index("-configuration") + 1], settings["configuration"])
                self.assertTrue(set(settings["settings"]) <= set(command))
                identity = self.check(kind)
                self.assertEqual(identity, self.check(kind, ["AllTests"]))
                self.assertRegex(identity["sha256"], r"^[0-9a-f]{64}$")

    def test_a_missing_or_unreadable_record_is_refused(self):
        self.refused("there is no Build/Products/finished-build.json; make the build with")
        write_products(self.derived, "release")
        self.refused("there is no Build/Products")
        for content in ["not json", "[]", "{}"]:
            (products_folder(self.derived) / RECORD).write_text(content)
            with self.subTest(content=content):
                self.refused("is unreadable")

    def test_another_kind_is_refused(self):
        finished("release", self.derived, self.root)
        self.refused("its kind is release, not debug", kind="debug")
        self.refused("its kind is release, not virtual-midi", kind="virtual-midi")

    def test_other_settings_are_refused(self):
        finished("release", self.derived, self.root)
        record = products_folder(self.derived) / RECORD
        original = json.loads(record.read_text())
        for key, value in [("settings", ["ENABLE_TESTABILITY=YES"]), ("configuration", "Debug"), ("version", 2)]:
            record.write_text(json.dumps(original | {key: value}))
            with self.subTest(key=key):
                self.refused(f"its {key} is")

    def test_another_app_identifier_is_refused_even_when_the_record_matches(self):
        for bundle in ["unipad.app", "unipadUITests-Runner.app"]:
            finished("virtual-midi", self.derived, self.root)
            products = products_folder(self.derived)
            info = products / "Debug-iphonesimulator" / bundle / "Info.plist"
            info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "kim.jisub.unipad"}))
            record = json.loads((products / RECORD).read_text())
            record["products"] = finished_build.product_hashes(products, "Debug")
            (products / RECORD).write_text(json.dumps(record))
            with self.subTest(bundle=bundle):
                self.refused(f"{re.escape(bundle)} is kim.jisub.unipad, but", kind="virtual-midi")

    def test_a_test_plan_without_exactly_its_own_run_file_is_refused(self):
        products = products_folder(self.derived)
        write_products(self.derived, "release", ["AllTests", "ReleaseFeatures"])
        with self.assertRaisesRegex(UnusableBuild, "test plan IPadReleaseFeatures, found 0"):
            finished_build.check_products(products, "release")
        finished_build.check_products(products, "release", ["ReleaseFeatures"])
        first = products / "unipad_ReleaseFeatures_iphonesimulator1.0-arm64.xctestrun"
        first.with_name("unipad_ReleaseFeatures_iphonesimulator2.0-arm64.xctestrun").write_bytes(first.read_bytes())
        with self.assertRaisesRegex(UnusableBuild, "test plan ReleaseFeatures, found 2"):
            finished_build.check_products(products, "release", ["ReleaseFeatures"])
        write_products(self.derived, "release")
        (products / "unipad_IPadReleaseFeatures_iphonesimulator1.0-arm64.xctestrun").write_bytes(
            plistlib.dumps({"TestPlan": {"Name": "ReleaseFeatures"}}))
        with self.assertRaisesRegex(UnusableBuild, "runs the test plan ReleaseFeatures, not IPadReleaseFeatures"):
            finished_build.check_products(products, "release", ["IPadReleaseFeatures"])

    def test_products_changed_or_lost_after_the_build_are_refused(self):
        products = products_folder(self.derived) / "Release-iphonesimulator/unipad.app"
        for change in [lambda: (products / "code").write_text("other"), lambda: (products / "code").unlink(),
                       lambda: (products / "added").write_text("new")]:
            finished("release", self.derived, self.root)
            self.check()
            change()
            self.refused("its files are not the ones that were built: Release-iphonesimulator/unipad.app/")

    def test_a_build_of_other_sources_is_refused_whatever_the_file_times_say(self):
        finished("release", self.derived, self.root)
        source = self.root / "unipad/App.swift"
        for change in [lambda: source.write_text("two"), source.unlink,
                       lambda: (source.write_text("one"), (self.root / "unipad/New.swift").write_text("new"))]:
            change()
            for path in self.root.rglob("*.swift"):
                os.utime(path, (0, 0))
            self.refused(r"not made from the current sources, which differ in unipad/")
        (self.root / "unipad/New.swift").unlink()
        self.check()

    def test_changes_outside_the_build_do_not_refuse_it(self):
        finished("release", self.derived, self.root)
        for name in ["README.md", "ci/tool.py", "unipad/.DS_Store", "unipad.xcodeproj/xcuserdata/state"]:
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / name).write_text("changed")
        self.check()

    def test_fixture_paths_must_lead_to_this_checkout(self):
        built = self.folder / "elsewhere"
        self.root.rename(built)
        finished("release", self.derived, built)
        (self.root / "unipad").mkdir(parents=True)
        (self.root / "unipad/App.swift").write_text("one")
        self.refused("read their fixtures from .*elsewhere, which is not this checkout; link it: ln -sfn")
        (built / "unipad/App.swift").unlink()
        (built / "unipad").rmdir()
        built.rmdir()
        self.refused("which is not this checkout")
        built.symlink_to(self.root)
        self.check()

    def test_a_failed_or_changing_build_leaves_nothing_to_reuse(self):
        def make_with(build):
            with patch("finished_build.ROOT", self.root), patch("finished_build.subprocess.run", side_effect=build), \
                    patch("builtins.print"):
                return make("release", self.derived)

        finished("release", self.derived, self.root)
        self.assertEqual(make_with(lambda command, cwd: subprocess.CompletedProcess(command, 65)), 65)
        self.refused("there is no Build/Products")

        def edited(command, cwd):
            write_products(self.derived, "release")
            (self.root / "unipad/App.swift").write_text("edited meanwhile")
            return subprocess.CompletedProcess(command, 0)

        with self.assertRaisesRegex(UnusableBuild, "sources changed during the build: unipad/App.swift"):
            make_with(edited)
        self.refused("there is no Build/Products")

    def test_the_command_reports_the_reason_and_fails(self):
        result = subprocess.run([sys.executable, str(ROOT / "ci/finished_build.py"), "check", "--kind", "debug",
                                 "--derived-data", str(self.derived)], capture_output=True, text=True, timeout=30)
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("The finished debug build in", result.stderr)


class SourceListTests(unittest.TestCase):
    """The build's own description decides what the finished build must match."""
    def test_every_project_folder_and_test_plan_counts_as_a_source(self):
        project = (ROOT / "unipad.xcodeproj/project.pbxproj").read_text()
        used = set(re.findall(r"^\t\t\tpath = (\w[\w.]*);$", project, re.M))
        used |= set(re.findall(r'relativePath = "?([\w.]+)', project))
        used |= {path for path in re.findall(r"path = ([\w.]+); sourceTree = \"<group>\"", project)}
        scheme = (ROOT / "unipad.xcodeproj/xcshareddata/xcschemes/unipad.xcscheme").read_text()
        plans = set(re.findall(r"container:(\w+)\.xctestplan", scheme))
        self.assertGreaterEqual(len(used), 6)
        self.assertEqual({path for path in used if path not in finished_build.SOURCES}, set())
        self.assertEqual(plans, set(PLANS))
        for source in finished_build.SOURCES:
            self.assertTrue((ROOT / source).exists(), source)

    def test_release_settings_match_the_screen_script(self):
        script = (ROOT / "ci/ui-tests.sh").read_text()
        settings = re.search(r"== Release \]\] && fixture_settings=\((.*)\)", script).group(1).split()
        self.assertEqual(settings, KINDS["release"]["settings"])


if __name__ == "__main__":
    unittest.main()
