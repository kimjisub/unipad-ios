"""Run preparation state and queue tests without an audio device or simulator."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class SoundPreparationTests(unittest.TestCase):
    def test_file_states_and_current_chain_queue(self):
        root = Path(__file__).resolve().parents[1]
        platform = Path(subprocess.check_output(
            ["xcrun", "--sdk", "macosx", "--show-sdk-platform-path"], text=True,
        ).strip())
        frameworks = platform / "Developer/Library/Frameworks"
        libraries = platform / "Developer/usr/lib"
        audio = root / "unipad/Services/Audio"
        sources = [audio / name for name in (
            "AudioAdmission.swift", "SoundFileLimits.swift", "SoundPreparation.swift", "SoundPreparationNotice.swift",
        )]
        sources += [root / "unipadTests" / name for name in (
            "SoundPreparationTests.swift", "SoundPreparationNoticeTests.swift",
        )]
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            main, executable = folder / "main.swift", folder / "preparation-tests"
            main.write_text("""import XCTest
let suite = XCTestSuite(name: "Sound preparation")
suite.addTest(SoundPreparationTests.defaultTestSuite)
suite.addTest(SoundPreparationNoticeTests.defaultTestSuite)
suite.run()
exit(suite.testRun?.hasSucceeded == true ? 0 : 1)
""")
            compiled = subprocess.run([
                "xcrun", "swiftc", "-D", "PREPARATION_STANDALONE",
                "-F", str(frameworks), "-I", str(libraries), "-L", str(libraries),
                "-Xlinker", "-rpath", "-Xlinker", str(frameworks),
                "-Xlinker", "-rpath", "-Xlinker", str(libraries),
                *map(str, sources), str(main), "-o", str(executable),
            ], capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout + result.stderr, end="")


if __name__ == "__main__":
    unittest.main()
