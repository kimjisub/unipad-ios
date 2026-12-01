#!/usr/bin/env python3
"""Generate owned, fixed references for an external pad-output check.

No playback, recording, device access, or third-party audio is involved. Existing
directories are refused so regenerating a reference cannot overwrite evidence.
The compressed references are encoded from generated tones by pinned encoders,
whose output bytes depend on their version; without them, pass the committed
fixture as `reuse_encoded` to copy those files after checking their hashes.
"""
import argparse
import array
import hashlib
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import wave

RATE = 48000
FRAMES = RATE
AMPLITUDE = 8000
FADE_FRAMES = 480
TONES = {
    "pad-a.wav": (440, 880),
    "pad-b.wav": (662, 998),
    "left.wav": (1110, 0),
    "right.wav": (0, 1374),
    "silence.wav": (0, 0),
}
# Real packs mostly store compressed sounds as 44.1 kHz MP3; Ogg Vorbis is the format
# the UniPack guide recommends. Both are decoded and resampled before they play.
ENCODED_RATE = 44100
ENCODED = {
    "pad-mp3.mp3": {"format": "mp3", "frequencies_hz": (520, 1240),
                    "encoder": ("lame", "--version", "LAME 64bits version 3.100"),
                    "arguments": ["--quiet", "--noreplaygain", "-b", "192"]},
    "pad-ogg.ogg": {"format": "ogg-vorbis", "frequencies_hz": (760, 1520),
                    "encoder": ("oggenc", "--version", "oggenc from vorbis-tools 1.4.3"),
                    "arguments": ["-Q", "-q", "6", "-s", "1"]},
}
MAPPING = [(1, 1, "pad-a.wav", 1), (1, 2, "pad-b.wav", 1), (1, 3, "left.wav", 1),
           (1, 4, "right.wav", 1), (1, 5, "silence.wav", 1), (1, 6, "pad-a.wav", 0),
           (2, 1, "pad-mp3.mp3", 1), (2, 2, "pad-ogg.ogg", 1)]


class EncoderUnavailable(RuntimeError):
    pass


def write_tone(path, frequencies, rate):
    """A stereo 16-bit tone of one second with 10 ms linear fades."""
    frames, fade = rate, rate // 100
    samples = array.array("h")
    for frame in range(frames):
        envelope = min(1, frame / fade, (frames - 1 - frame) / fade)
        for hz in frequencies:
            samples.append(round(AMPLITUDE * envelope * math.sin(2 * math.pi * hz * frame / rate)))
    if sys.byteorder != "little":
        samples.byteswap()
    with wave.open(str(path), "wb") as sound:
        sound.setparams((2, 2, rate, frames, "NONE", "not compressed"))
        sound.writeframes(samples.tobytes())


def encoder_command(name, source, destination):
    tool, version_flag, version = ENCODED[name]["encoder"]
    executable = shutil.which(tool)
    if not executable:
        raise EncoderUnavailable(f"{tool} is not installed")
    reported = subprocess.run([executable, version_flag], capture_output=True, text=True).stdout
    if version not in reported:
        raise EncoderUnavailable(f"{tool} is not {version}; its output would not match the fixture")
    if tool == "lame":
        return [executable, *ENCODED[name]["arguments"], str(source), str(destination)]
    return [executable, *ENCODED[name]["arguments"], "-o", str(destination), str(source)]


def encoders_available():
    try:
        for name in ENCODED:
            encoder_command(name, "source.wav", "destination")
    except EncoderUnavailable:
        return False
    return True


def encode(name, destination):
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "source.wav"
        write_tone(source, ENCODED[name]["frequencies_hz"], ENCODED_RATE)
        subprocess.run(encoder_command(name, source, destination), check=True)


def generate(root: Path, *, reuse_encoded: Path | None = None) -> dict:
    """Write a new UniPack and its reference manifest; preserve any existing path."""
    root = Path(root)
    if reuse_encoded is not None:
        committed = json.loads((Path(reuse_encoded) / "manifest.json").read_text())["sha256"]
        for name in ENCODED:
            data = (Path(reuse_encoded) / "sounds" / name).read_bytes()
            if hashlib.sha256(data).hexdigest() != committed[f"sounds/{name}"]:
                raise ValueError(f"{name} does not match its committed hash")
    root.mkdir(parents=True, exist_ok=False)
    (root / "sounds").mkdir()
    (root / "info").write_text(
        "title=Audio Output Fixture\nproducerName=Tests\n"
        "buttonX=8\nbuttonY=8\nchain=1\nsquareButton=true\n", encoding="utf-8")
    (root / "keySound").write_text(
        "".join(f"1 {row} {column} {name} {plays}\n" for row, column, name, plays in MAPPING),
        encoding="utf-8")
    for name, frequencies in TONES.items():
        write_tone(root / "sounds" / name, frequencies, RATE)
    for name in ENCODED:
        if reuse_encoded is None:
            encode(name, root / "sounds" / name)
        else:
            shutil.copyfile(Path(reuse_encoded) / "sounds" / name, root / "sounds" / name)
    manifest = {
        "fixture_version": 2,
        "sample_rate": RATE,
        "frames_per_sound": FRAMES,
        "sample_format": "s16le",
        "channel_order": ["left", "right"],
        "peak_amplitude": AMPLITUDE,
        "fade_frames": FADE_FRAMES,
        "frequencies_hz": {name: list(hz) for name, hz in TONES.items()}
                          | {name: list(spec["frequencies_hz"]) for name, spec in ENCODED.items()},
        "encoded": {name: {"format": spec["format"], "source_sample_rate": ENCODED_RATE,
                           "source_frames": ENCODED_RATE, "source_fade_frames": ENCODED_RATE // 100,
                           "encoder": spec["encoder"][2], "arguments": spec["arguments"]}
                    for name, spec in ENCODED.items()},
        "pads": [{"chain": 1, "row": row, "column": column, "sound": name,
                  "total_plays": plays, "held_loop": plays == 0}
                 for row, column, name, plays in MAPPING],
        "unmapped_control": {"chain": 1, "row": 1, "column": 8},
        "sha256": {path.relative_to(root).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
                   for path in sorted(root.rglob("*")) if path.is_file()},
    }
    (root / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new directory for the reference pack")
    parser.add_argument("--reuse-encoded", type=Path,
                        help="copy the compressed references from this fixture instead of encoding")
    args = parser.parse_args()
    print(json.dumps(generate(args.output, reuse_encoded=args.reuse_encoded), indent=2))


if __name__ == "__main__":
    main()
