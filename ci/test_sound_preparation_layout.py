"""Check the production layout calculation's preparation margin without rendering a screen."""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


class SoundPreparationLayoutTests(unittest.TestCase):
    def test_preparation_margin_does_not_overlap_pads_or_chain_strips(self):
        root = Path(__file__).resolve().parents[1]
        source = (root / "unipad/Views/Play/PlayView.swift").read_text()
        layout = source[source.index("struct PlayLayout {"):]
        layout = layout.split("/// The sound files of a pack", 1)[0]
        model = (root / "unipad/ViewModels/PlayViewModel.swift").read_text()
        count = re.search(r"static let topBarCount = (\d+)", model).group(1)
        probe = r'''
var failures = 0
func check(_ value: Bool, _ name: String) {
    if !value { print("FAIL: \(name)"); failures += 1 }
}
for (width, height) in [(750.0, 381.0), (1376, 1012), (1194, 814), (507, 1012), (390, 844), (320, 600)] {
    for (rows, columns) in [(8, 8), (4, 3), (16, 2), (2, 16)] {
        for allSides in [false, true] {
            let size = CGSize(width: width, height: height)
            let natural = PlayLayout(viewSize: size, buttonX: rows, buttonY: columns, showAllSides: allSides, reservedWidth: 56)
            let fitted = natural.preparationWidth >= 110 ? natural : PlayLayout(
                viewSize: size, buttonX: rows, buttonY: columns, showAllSides: allSides,
                reservedWidth: 56, reservedLeadingWidth: 140)
            let status = CGRect(x: 8, y: 8, width: fitted.preparationWidth, height: height - 16)
            let pads = CGRect(x: fitted.padCenterX - fitted.gridWidth / 2, y: fitted.padCenterY - fitted.gridHeight / 2,
                              width: fitted.gridWidth, height: fitted.gridHeight)
            let side = fitted.chainWidth * 8
            var chains = [
                CGRect(x: pads.minX - fitted.chainWidth, y: fitted.padCenterY - side / 2, width: fitted.chainWidth, height: side),
                CGRect(x: pads.maxX, y: fitted.padCenterY - side / 2, width: fitted.chainWidth, height: side)
            ]
            if allSides {
                chains += [
                    CGRect(x: fitted.padCenterX - side / 2, y: pads.minY - fitted.chainHeight, width: side, height: fitted.chainHeight),
                    CGRect(x: fitted.padCenterX - side / 2, y: pads.maxY, width: side, height: fitted.chainHeight)
                ]
            }
            let label = "\(width)x\(height), \(rows)x\(columns), all sides \(allSides)"
            check(status.width >= 110, "status has usable width: \(label)")
            check(!status.intersects(pads), "status clears pads: \(label)")
            check(chains.allSatisfy { !status.intersects($0) }, "status clears every chain strip: \(label)")
            check(chains.allSatisfy { $0.minX >= -0.001 && $0.maxX <= width - 56 + 0.001 }, "chains clear the menu: \(label)")
            if width == 750 && rows == 8 && columns == 8 && !allSides {
                check(fitted.cellSize == height / 8, "ordinary phone pad size stays unchanged")
                check(fitted.padCenterX == width / 2, "ordinary phone pads stay centred")
            }
        }
    }
}
print("Layout margin: \(failures) failures")
exit(failures == 0 ? 0 : 1)
'''
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            main, executable = folder / "main.swift", folder / "layout-probe"
            main.write_text("import SwiftUI\nenum PlayViewModel { static let topBarCount = " + count + " }\n" + layout + probe)
            built = subprocess.run(["xcrun", "swiftc", str(main), "-o", str(executable)],
                                   capture_output=True, text=True, timeout=120)
            self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout, end="")


if __name__ == "__main__":
    unittest.main()
