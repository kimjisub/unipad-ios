"""Check the UI helper's drag distances for short landscape help bodies."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class ScrollStepTests(unittest.TestCase):
    def test_distant_questions_use_bounded_steps_in_both_directions(self):
        root = Path(__file__).resolve().parents[1]
        source = (root / "unipadUITests/UITestSupport.swift").read_text()
        start = source.index("    private static func nearbyShift(")
        end = source.index("    /// Drags the content", start)
        method = source[start:end].replace("private static func", "static func")
        program = "import Foundation\nimport CoreGraphics\nstruct Support {\n" + method + r'''
}
let viewport = CGRect(x: 200, y: 170, width: 640, height: 195)
for y in [-300.0, 100.0, 340.0, 800.0] {
    let row = CGRect(x: 216, y: y, width: 608, height: 44)
    guard let shift = Support.nearbyShift(of: row, into: viewport, shortDragsOnly: true) else {
        print("FAIL: offscreen question at \(y) falls back to an uncontrolled swipe")
        exit(1)
    }
    guard abs(shift) <= viewport.height * 0.6,
          (y < viewport.minY ? shift < 0 : shift > 0) else {
        print("FAIL: wrong direction or drag outside body: \(shift)")
        exit(1)
    }
}
guard Support.nearbyShift(of: CGRect(x: 216, y: 200, width: 608, height: 44),
                         into: viewport) == nil else { exit(1) }
guard Support.nearbyShift(of: CGRect(x: 216, y: 800, width: 608, height: 44),
                         into: viewport) == nil else {
    print("FAIL: other scroll helpers changed without opting in")
    exit(1)
}

// A nearly full-height question leaves little room for a fixed edge margin.
// Allow four points of gesture settling, without increasing the eight-drag budget.
let shortBody = CGRect(x: 117, y: 161, width: 640, height: 213)
for initialY in [140.0, 350.0] {
    var row = CGRect(x: 133, y: initialY, width: 608, height: 195.3333333333)
    var visible = false
    for _ in 0..<8 {
        if row.minY >= shortBody.minY && row.maxY <= shortBody.maxY {
            visible = true
            break
        }
        guard let shift = Support.nearbyShift(of: row, into: shortBody, shortDragsOnly: true) else {
            print("FAIL: tall question has no bounded correction")
            exit(1)
        }
        row.origin.y -= shift + (shift > 0 ? 4 : -4)
    }
    guard visible else {
        print("FAIL: tall question oscillates between the body edges")
        exit(1)
    }
}

print("PASS: distant and nearby questions use bounded drags; visible rows stay still")
'''
        scratch = os.environ.get("UNIPAD_TEST_TMPDIR") or os.environ.get("RUNNER_TEMP")
        with tempfile.TemporaryDirectory(dir=scratch) as directory:
            folder = Path(directory)
            (folder / "main.swift").write_text(program)
            compiled = subprocess.run(
                ["xcrun", "swiftc", "-warnings-as-errors", str(folder / "main.swift"),
                 "-o", str(folder / "probe")], capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            result = subprocess.run([str(folder / "probe")], capture_output=True, text=True, timeout=20)
            print(result.stdout, end="")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
