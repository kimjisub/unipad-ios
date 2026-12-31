"""Exercise the production PCM loader on macOS with output disabled, without a simulator."""
from pathlib import Path
import platform
import re
import subprocess
import tempfile
import unittest


def project_macos_target(root):
    """The probe builds for the macOS version the project declares, as the app does, not for the
    host's SDK version: otherwise it reports deprecations the app's own build never sees."""
    versions = set(re.findall(r"MACOSX_DEPLOYMENT_TARGET = ([0-9.]+);",
                              (root / "unipad.xcodeproj/project.pbxproj").read_text()))
    if len(versions) != 1:
        raise AssertionError(f"expected one macOS deployment target in the project, found {sorted(versions)}")
    return f"{platform.machine()}-apple-macos{versions.pop()}"


class SoundPreparationLoadingTests(unittest.TestCase):
    def test_current_chain_priority_and_unique_progress(self):
        root = Path(__file__).resolve().parents[1]
        audio = root / "unipad/Services/Audio"
        sources = [audio / name for name in (
            "SoundEngine.swift", "SoundFileLimits.swift", "SoundPreparation.swift", "AudioAdmission.swift",
            "AutoPlaySoundRequirements.swift",
            "AudioSessionWorker.swift", "AudioSessionGate.swift", "AudioRead.swift", "AudioFileInspection.swift",
            "FlacAudioInspection.swift", "Mp4AudioInspection.swift", "Mp4OpusOggStream.swift", "OggAudioInspection.swift",
        )]
        sources += [root / "unipad/Models" / name for name in (
            "UniPack.swift", "Sound.swift", "AutoPlay.swift", "LedAnimation.swift",
        )]
        sources += [root / "unipad/Services/ChainObserver.swift", root / "ci/sound_preparation_loading_probe.swift"]
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            executable = folder / "loading-probe"
            built = subprocess.run(["xcrun", "swiftc", "-target", project_macos_target(root), "-parse-as-library",
                                    *map(str, sources), "-o", str(executable)],
                                   capture_output=True, text=True, timeout=120)
            self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
            self.assertNotIn("warning:", built.stdout + built.stderr, built.stdout + built.stderr)
            result = subprocess.run([str(executable), str(folder)], capture_output=True, text=True, timeout=90)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout, end="")


if __name__ == "__main__":
    unittest.main()
