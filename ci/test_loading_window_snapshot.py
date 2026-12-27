"""Exercise the UI test's actual observation code while loading ends during a read.

The fake app advances to the pad grid immediately after returning a snapshot (or
after a live bar frame read). The captured hierarchy must still reject text in
the loading window, and a later screen must not invalidate a clean observation.
"""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[1] / "unipadUITests/PlayLoadingWindowUITests.swift"


def probe_program(source):
    start = source.index("        // The window shows")
    end = source.index('        XCTAssertTrue(app.otherElements["playPadGrid"]', start)
    observation = source[start:end]
    helpers = source[end:].split("\n    }\n", 1)[1].rsplit("}", 1)[0].replace("@MainActor", "")
    return r'''
import Foundation
import CoreGraphics
var failures: [String] = []
func XCTAssertTrue(_ result: Bool, _ message: String) {
    if !result { failures.append(message) }
}
func XCTFail(_ message: String) { failures.append(message) }
func XCTAssertEqual(_ result: [String], _ expected: [String], _ message: String) {
    if result != expected { failures.append(message + ": " + result.description) }
}
enum Kind { case other, progressIndicator, staticText }
struct XCUIElementSnapshot {
    var elementType: Kind = .other
    var identifier = ""
    var label = ""
    var frame = CGRect.zero
    var children: [XCUIElementSnapshot] = []
    var dictionaryRepresentation: [String: String] { ["label": label] }
}
final class XCUIApplication {
    let captured: XCUIElementSnapshot
    var finished = false
    var snapshotReads = 0
    init(_ captured: XCUIElementSnapshot) { self.captured = captured }
    func snapshot() throws -> XCUIElementSnapshot {
        snapshotReads += 1
        finished = true
        return captured
    }
    var progressIndicators: Query { Query(app: self, kind: .progressIndicator) }
    var otherElements: Query { Query(app: self, kind: .other) }
    var staticTexts: Query { Query(app: self, kind: .staticText) }
}
struct Query {
    let app: XCUIApplication
    let kind: Kind
    var firstMatch: Element { Element(app: app, kind: kind) }
    subscript(_ identifier: String) -> Element { Element(app: app, kind: kind) }
    var allElementsBoundByIndex: [Element] { [] } // loading has already ended
}
struct Element {
    let app: XCUIApplication
    let kind: Kind
    var exists: Bool { kind == .progressIndicator ? !app.finished : app.finished }
    var frame: CGRect { app.finished = true; return barFrame }
    var label: String { "" }
}
final class XCTAttachment {
    enum Lifetime { case keepAlways }
    var lifetime = Lifetime.keepAlways
    var name = ""
    init(string: String) {}
}
enum UITestSupport { static func attachScreenshot(_ name: String, to: Probe) {} }
final class Probe {
    func add(_ attachment: XCTAttachment) {}
    func observe(_ app: XCUIApplication) throws {
        let language = "en"
''' + observation + r'''
    }
''' + helpers + r'''
}
let barFrame = CGRect(x: 100, y: 200, width: 232, height: 4)
let bar = XCUIElementSnapshot(elementType: .progressIndicator,
    identifier: "packLoadingProgress", label: "loading", frame: barFrame)
func tree(_ nodes: [XCUIElementSnapshot]) -> XCUIElementSnapshot {
    XCUIElementSnapshot(children: [XCUIElementSnapshot(children: nodes)])
}
func text(_ label: String, y: CGFloat) -> XCUIElementSnapshot {
    XCUIElementSnapshot(elementType: .staticText, label: label,
        frame: CGRect(x: 100, y: y, width: 100, height: 20))
}
var passed = true
func check(_ name: String, _ snapshot: XCUIElementSnapshot, failure: String? = nil) throws {
    failures = []
    let app = XCUIApplication(snapshot)
    try Probe().observe(app)
    let expected = failure.map { expected in
        failures.count == 1 && failures[0].hasPrefix(expected)
    } ?? failures.isEmpty
    let ok = expected && app.snapshotReads == 1
    print(ok ? "PASS" : "FAIL", name, "failures:", failures)
    passed = passed && ok
}
let wordsFailure = "the loading window says more than its bar:"
let missingFailure = "the loading window never appeared"
try check("clean snapshot survives loading finishing", tree([bar]))
try check("English title above bar", tree([bar, text("Loading", y: 160)]), failure: wordsFailure)
try check("Korean step below bar", tree([bar, text("소리 준비 중", y: 220)]), failure: wordsFailure)
try check("static loading is still visible text", tree([bar, text("loading", y: 180)]), failure: wordsFailure)
try check("outside text is not in the window", tree([bar, text("Library", y: 20)]))
let grid = XCUIElementSnapshot(identifier: "playPadGrid")
try check("pads without ever seeing the bar", tree([grid]), failure: missingFailure)
var unrelated = bar
unrelated.identifier = "downloadProgress"
try check("a different progress bar is not loading", tree([unrelated, grid]), failure: missingFailure)
var empty = bar
empty.frame = .zero
try check("zero sized bar is not observed", tree([empty, grid]), failure: missingFailure)
exit(passed ? 0 : 1)
'''


class LoadingWindowSnapshotTests(unittest.TestCase):
    def test_observation_uses_one_hierarchy_even_if_loading_finishes(self):
        scratch = os.environ.get("UNIPAD_TEST_TMPDIR") or os.environ.get("RUNNER_TEMP")
        with tempfile.TemporaryDirectory(dir=scratch) as directory:
            folder = Path(directory)
            source = folder / "probe.swift"
            source.write_text(probe_program(SOURCE.read_text()))
            compiled = subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(source),
                                       "-o", str(folder / "probe")],
                                      capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            result = subprocess.run([str(folder / "probe")], capture_output=True, text=True, timeout=60)
            print(result.stdout, end="")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
