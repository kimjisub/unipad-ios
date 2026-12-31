import unittest
import hashlib
import json
import plistlib
import re
from types import SimpleNamespace
from pathlib import Path
import tempfile
from unittest.mock import patch
from native_grammar_results import summarize
import native_grammar_results
import run_native_grammar
from run_native_grammar import tree_sha256


def case(name, result="Passed", children=None):
    return {"nodeType": "Test Case", "nodeIdentifier": name, "name": name,
            "result": result, "children": children or []}


ROOT = Path(__file__).resolve().parent.parent


def identifiers_in(source):
    """Every function in one Swift source, named as xcresult names a test: `Outer/Suite/test(label:_:)`."""
    found, suites = set(), []
    for line in source.splitlines():
        declaration = re.match(r"( *)(?:(?:@\w+(?:\(.*\))?|[\w()]+) )*?"
                               r"(?:(?:struct|class|extension|enum|actor) (?!(?:func|var|let|subscript)\b)(\w+)"
                               r"|func (\w+)\(((?:[^()]|\([^()]*\))*)\))", line)
        if not declaration:
            continue
        indent, suite, function, parameters = declaration.groups()
        # A type at this depth or deeper has ended, so what follows it belongs to the type around it.
        suites = [s for s in suites if s[0] < len(indent)]
        if suite:
            suites.append((len(indent), suite))
        elif suites:
            # A tuple or generic type has commas of its own.
            parameters = re.sub(r"\([^()]*\)|<[^<>]*>", "", parameters)
            labels = "".join(part.split()[0].rstrip(":") + ":" for part in parameters.split(",") if part.strip())
            found.add("/".join([name for _, name in suites] + [f"{function}({labels})"]))
    return found


def source_test_identifiers():
    paths = [*ROOT.glob("unipadTests/**/*.swift"), *ROOT.glob("unipadUITests/**/*.swift")]
    return set().union(*(identifiers_in(path.read_text()) for path in paths))


class NativeGrammarResultsTests(unittest.TestCase):
    def test_every_mapped_test_exists_in_the_sources(self):
        # A renamed test would otherwise leave its rule unverified without saying why.
        mapping = json.loads((ROOT / "ci/native_grammar_mapping.json").read_text())
        mapped = {name for entry in mapping.values() for name in entry["tests"]}
        self.assertEqual(mapped - source_test_identifiers(), set())

    def test_a_test_belongs_to_the_type_around_it(self):
        source = """
final class HeldButtonTests: XCTestCase {
    private struct WaitFailed: Error {}
    @MainActor override class func setUp() {
    }
    func testAfterANestedType() async throws {
        func press() {}
    }
    private enum Finger {
        case first
        static func at(_ index: Int) -> Finger { .first }
    }
    class var shared: Int { 0 }
    @Test("two (packs)", arguments: [1]) func labels(first: Int, _ second: (a: Int, b: Int)) {}
}
@Suite struct OtherTests {
    @Test func nextSuite() {}
}
"""
        self.assertEqual(identifiers_in(source), {
            "HeldButtonTests/setUp()", "HeldButtonTests/testAfterANestedType()", "HeldButtonTests/press()",
            "HeldButtonTests/Finger/at(_:)", "HeldButtonTests/labels(first:_:)", "OtherTests/nextSuite()"})

    def test_a_nested_suite_is_reported_under_the_name_the_sources_give(self):
        source = """
struct OuterTests {
    final @MainActor class InnerTests {
        @Test func one() {}
    }
}
"""
        self.assertEqual(identifiers_in(source), {"OuterTests/InnerTests/one()"})
        for reported in ["OuterTests/InnerTests/one()", "unipadTests/OuterTests/InnerTests/one()"]:
            self.assertEqual(self.status_of("OuterTests/InnerTests/one()", reported), "passed")

    def test_only_a_whole_suite_name_matches(self):
        for reported in ["OtherSuite/one()", "Suite/one()/more()", "Suite/another()", "one()"]:
            self.assertEqual(self.status_of("Suite/one()", reported), "unverified")
        self.assertEqual(self.status_of("Outer/Suite/one()", "Suite/one()"), "unverified")

    def status_of(self, mapped, reported):
        tree = {"testNodes": [case(reported)], "devices": [{"deviceId": "sim", "osVersion": "27.0"}]}
        return summarize(tree, {"F-06": {"tests": [mapped]}}, 0)["F-06"]["status"]

    def test_raw_bundle_digest_sorts_relative_path_strings(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            names = ["Data/x", "Data-1", "Data.plist"]
            for name in names:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(name.encode())
            expected = hashlib.sha256()
            for name in sorted(names):
                expected.update(name.encode() + b"\0")
                expected.update(hashlib.sha256(name.encode()).digest())
            self.assertEqual(tree_sha256(root), expected.hexdigest())

    def test_both_entry_points_write_the_same_report_without_devices(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = root / "run"
            argv = ["run_native_grammar.py", "--udid", "sim", "--case-sensitive-root", str(root),
                    "--derived-data", str(root / "build"), "--out", str(output),
                    "--grammar-version", "G2", "--grammar-revision", "revision"]

            def fake_run(command, **kwargs):
                if "build-for-testing" in command:
                    products = root / "build/Build/Products"
                    products.mkdir(parents=True)
                    (products / "unipad_AllTests_iphonesimulator27.0-arm64.xctestrun").write_bytes(plistlib.dumps({
                        "TestConfigurations": [{"TestTargets": [{"EnvironmentVariables": {}}]}]}))
                elif "test-without-building" in command:
                    (output / "NativeGrammar.xcresult").mkdir()
                return SimpleNamespace(returncode=0, stdout=json.dumps({"testNodes": [case("Other/소리()")]}, ensure_ascii=False), stderr="")

            with patch("sys.argv", argv), patch.object(run_native_grammar, "capture", return_value="소리"), \
                    patch.object(run_native_grammar.subprocess, "check_output", return_value=b""), \
                    patch.object(run_native_grammar.subprocess, "run", side_effect=fake_run):
                self.assertEqual(run_native_grammar.main(), 0)
            standalone = root / "standalone.json"
            with patch("sys.argv", ["native_grammar_results.py", "--tests", str(output / "tests.json"),
                                    "--metadata", str(output / "metadata.json"), "--out", str(standalone)]):
                native_grammar_results.main()
            paths = [output / "ios-native.json", standalone]
            for path in paths:
                self.assertIn("소리", path.read_text())
            reports = [json.loads(path.read_text()) for path in paths]
            for report in reports:
                self.assertTrue(report.pop("generatedAt"))
                self.assertEqual(report["environment"], [])
                self.assertTrue(all(rule["status"] == "unverified" for rule in report["rules"].values()))
            self.assertEqual(*reports)

    def test_build_uses_the_full_test_plan_when_the_scheme_has_two(self):
        # Without -testPlan, build-for-testing writes one xctestrun per scheme test plan.
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = root / "run"
            argv = ["run_native_grammar.py", "--udid", "sim", "--case-sensitive-root", str(root),
                    "--derived-data", str(root / "build"), "--out", str(output),
                    "--grammar-version", "G2", "--grammar-revision", "revision"]
            builds = []

            def fake_run(command, **kwargs):
                if "build-for-testing" in command:
                    builds.append(command)
                    products = root / "build/Build/Products"
                    products.mkdir(parents=True, exist_ok=True)
                    plans = [command[command.index("-testPlan") + 1]] if "-testPlan" in command \
                        else ["AllTests", "ReleaseFeatures"]
                    for plan in plans:
                        (products / f"unipad_{plan}_iphonesimulator27.0-arm64.xctestrun").write_bytes(plistlib.dumps({
                            "TestConfigurations": [{"TestTargets": [{"EnvironmentVariables": {"PLAN": plan}}]}]}))
                elif "test-without-building" in command:
                    (output / "NativeGrammar.xcresult").mkdir()
                return SimpleNamespace(returncode=0, stdout=json.dumps({"testNodes": []}), stderr="")

            with patch("sys.argv", argv), patch.object(run_native_grammar, "capture", return_value=""), \
                    patch.object(run_native_grammar.subprocess, "check_output", return_value=b""), \
                    patch.object(run_native_grammar.subprocess, "run", side_effect=fake_run):
                self.assertEqual(run_native_grammar.main(), 0)
            self.assertEqual(builds[0][builds[0].index("-testPlan") + 1], "AllTests")
            configured = plistlib.loads((output / "configured.xctestrun").read_bytes())
            self.assertEqual(configured["TestConfigurations"][0]["TestTargets"][0]["EnvironmentVariables"]["PLAN"],
                             "AllTests")

    def test_raw_bundle_digest_binds_names_and_contents_independently_of_creation_order(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            first, second = root / "first", root / "second"
            first.mkdir(); second.mkdir()
            for name in ["a", "b"]:
                (first / name).write_text(name)
            for name in ["b", "a"]:
                (second / name).write_text(name)
            self.assertEqual(tree_sha256(first), tree_sha256(second))
            (second / "b").write_text("changed")
            self.assertNotEqual(tree_sha256(first), tree_sha256(second))
            (second / "b").write_text("b")
            (second / "b").rename(second / "c")
            self.assertNotEqual(tree_sha256(first), tree_sha256(second))

    def report(self, nodes, code=0, devices=None):
        return summarize({"testNodes": nodes, "devices": [{"deviceId": "sim", "osVersion": "27.0"}] if devices is None else devices},
                         {"F-06": {"tests": ["Suite/one()", "Suite/two()"]}}, code)

    def test_every_linked_test_is_required(self):
        self.assertEqual(self.report([case("Suite/one()")])["F-06"]["status"], "unverified")

    def test_skipped_and_expected_failure_are_not_passes(self):
        for result in ["Skipped", "Expected Failure", "unknown"]:
            self.assertEqual(self.report([case("Suite/one()"), case("Suite/two()", result)])["F-06"]["status"], "unverified")

    def test_failed_repetition_is_not_erased_by_a_pass(self):
        nodes = [case("Suite/one()", "Passed", [
            {"nodeType": "Repetition", "name": "1", "result": "Failed"},
            {"nodeType": "Repetition", "name": "2", "result": "Passed"}]), case("Suite/two()")]
        self.assertEqual(self.report(nodes)["F-06"]["status"], "failed")

    def test_nonzero_exit_and_unknown_environment_cannot_confirm(self):
        nodes = [case("Suite/one()"), case("Suite/two()")]
        self.assertEqual(self.report(nodes, code=65)["F-06"]["status"], "unverified")
        self.assertEqual(self.report(nodes, devices=[])["F-06"]["status"], "unverified")

    def test_unrelated_failure_does_not_mark_passing_linked_tests_failed(self):
        nodes = [case("Suite/one()"), case("Suite/two()"), case("Other/timedOut()", "Failed")]
        self.assertEqual(self.report(nodes, code=65)["F-06"]["status"], "unverified")

    def test_unselected_rules_remain_unverified_when_selected_tests_fail(self):
        self.assertEqual(self.report([case("Other/selected()", "Failed")], code=65)["F-06"]["status"], "unverified")

    def test_linked_failure_is_failed_even_if_other_linked_tests_are_missing(self):
        self.assertEqual(self.report([case("Suite/one()", "Failed")], code=65)["F-06"]["status"], "failed")

    def test_all_observed_tests_pass(self):
        self.assertEqual(self.report([case("Suite/one()"), case("Suite/two()")])["F-06"]["status"], "passed")

    def test_empty_mapping_never_confirms_an_unimplemented_format(self):
        for code in [0, 65]:
            result = summarize({"testNodes": [], "devices": [{"deviceId": "sim", "osVersion": "27.0"}]}, {"A-03": {"tests": []}}, code)
            self.assertEqual(result["A-03"]["status"], "unverified")
