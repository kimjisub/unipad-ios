#!/usr/bin/env python3
"""Make a test build once, on this Mac or another, and check it before tests use it.

    python3 ci/finished_build.py make  --kind KIND --derived-data DIR
    python3 ci/finished_build.py check --kind KIND --derived-data DIR [--plan PLAN ...]

`make` builds the app and its tests for every arm64 iOS simulator with the settings the
test scripts use, and records in DIR/Build/Products/finished-build.json what it built from
and the hash of what came out. Only DIR/Build/Products has to be copied to the Mac that
runs the tests. No simulator is needed or touched.

`check` prints that record's identity as JSON, or says why the build cannot be used and
exits 1: missing or incomplete, another kind, other settings, app identifier or test plans,
or made from sources that differ from this checkout. The tests read their fixtures by the
path they were compiled at, so that path must lead to this checkout too.

`make` needs only the Python that comes with Xcode (3.9).
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
RECORD = "finished-build.json"
PLANS = ("AllTests", "ReleaseFeatures", "IPadReleaseFeatures")
APP = "kim.jisub.unipad"
MIDI_APP = "io.unipad.tests.virtual-midi"
KINDS = {
    # ci/ui-tests.sh with UNIPAD_UI_TEST_CONFIGURATION=Release: screen and unit stages.
    "release": {"configuration": "Release", "app": APP, "runner": APP + "UITests.xctrunner",
                "settings": ["UNIPAD_TEST_CONDITIONS=UNIPAD_RELEASE_TESTS", "ENABLE_TESTABILITY=YES"]},
    # ci/ui-tests.sh by default, and ci/midi-input-tests.sh.
    "debug": {"configuration": "Debug", "app": APP, "runner": APP + "UITests.xctrunner", "settings": []},
    # ci/virtual_launchpad_roundtrip.py: an app of its own beside the normal one.
    "virtual-midi": {"configuration": "Debug", "app": MIDI_APP, "runner": MIDI_APP + ".xctrunner",
                     "settings": ["PRODUCT_BUNDLE_IDENTIFIER=" + MIDI_APP]},
}
# Everything the project compiles or bundles. Its folders take in new files by themselves,
# so files Git does not know count too.
SOURCES = ("unipad", "unipadTests", "unipadUITests", "unipadTestSupport", "BundledThemes.bundle", "Vendor",
           "unipad.xcodeproj/project.pbxproj", "unipad.xcodeproj/xcshareddata",
           "unipad.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
           *(plan + ".xctestplan" for plan in PLANS))
# Left by Finder, Xcode and SwiftPM; never part of a build.
NOT_SOURCES = {".DS_Store", ".build", ".swiftpm", "build", "xcuserdata"}


class UnusableBuild(Exception):
    pass


def file_hash(path):
    if path.is_symlink():
        return "link:" + os.readlink(path)
    digest = hashlib.sha256()
    with path.open("rb") as content:
        for block in iter(lambda: content.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def file_hashes(root, entries, ignored=frozenset()):
    """Every file under `entries` (relative to `root`) with its hash."""
    hashes = {}

    def add(path):
        if path.is_dir() and not path.is_symlink():
            for child in path.iterdir():
                if child.name not in ignored:
                    add(child)
        elif path.is_symlink() or path.exists():
            hashes[path.relative_to(root).as_posix()] = file_hash(path)

    for entry in entries:
        add(root / entry)
    return hashes


def combined_hash(hashes):
    return hashlib.sha256(json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def source_hashes():
    return file_hashes(ROOT, SOURCES, NOT_SOURCES)


def products_folder(derived):
    return Path(derived) / "Build/Products"


def product_hashes(products, configuration):
    """What a test run launches: the app with its unit tests, the UI test runner and the run files."""
    entries = [path.name for path in products.glob("*.xctestrun")]
    entries += [path.relative_to(products).as_posix()
                for path in products.glob(configuration + "-iphonesimulator/*.app")]
    return file_hashes(products, entries)


def differences(before, after):
    """The files that differ, a few by name."""
    changed = sorted(name for name in before.keys() | after.keys() if before.get(name) != after.get(name))
    more = f" and {len(changed) - 3} more" if len(changed) > 3 else ""
    return ", ".join(changed[:3]) + more


def check_products(products, kind, plans=PLANS):
    """Read from the build itself: its app identifiers and one run file per test plan."""
    expected = KINDS[kind]
    folder = products / (expected["configuration"] + "-iphonesimulator")
    for name, identifier in [("unipad.app", expected["app"]), ("unipadUITests-Runner.app", expected["runner"])]:
        try:
            found = plistlib.loads((folder / name / "Info.plist").read_bytes()).get("CFBundleIdentifier")
        except (OSError, plistlib.InvalidFileException) as error:
            raise UnusableBuild(f"{folder.name}/{name} is missing or unreadable") from error
        if found != identifier:
            raise UnusableBuild(f"{name} is {found}, but a {kind} build is {identifier}")
    if not (folder / "unipad.app/PlugIns/unipadTests.xctest").is_dir():
        raise UnusableBuild("the app does not contain the unit tests")
    for plan in plans:
        files = list(products.glob(f"unipad_{plan}_*.xctestrun"))
        if len(files) != 1:
            raise UnusableBuild(f"it needs exactly one run file for the test plan {plan}, found {len(files)}")
        name = plistlib.loads(files[0].read_bytes()).get("TestPlan", {}).get("Name")
        if name != plan:
            raise UnusableBuild(f"{files[0].name} runs the test plan {name}, not {plan}")


def build_command(kind, derived):
    settings = KINDS[kind]
    return ["xcodebuild", "build-for-testing", "-quiet", "-project", "unipad.xcodeproj", "-scheme", "unipad",
            "-configuration", settings["configuration"], "-destination", "generic/platform=iOS Simulator",
            "-derivedDataPath", str(derived), "-onlyUsePackageVersionsFromResolvedFile", "ARCHS=arm64",
            "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "UNIPAD_WARNINGS_AS_ERRORS=YES",
            *settings["settings"]]


def make(kind, derived):
    derived = Path(derived).resolve()
    products = products_folder(derived)
    # A build that fails or is stopped must not pass as the earlier one.
    for stale in [products / RECORD, *products.glob("*.xctestrun")]:
        if stale.exists():
            stale.unlink()
    sources = source_hashes()
    command = build_command(kind, derived)
    code = subprocess.run(command, cwd=ROOT).returncode
    if code:
        print(f"The {kind} build failed (exit {code}).", file=sys.stderr)
        return code
    changed = differences(sources, source_hashes())
    if changed:
        raise UnusableBuild(f"sources changed during the build: {changed}")
    check_products(products, kind)
    built = product_hashes(products, KINDS[kind]["configuration"])
    record = {"version": 1, "kind": kind, "configuration": KINDS[kind]["configuration"],
              "settings": KINDS[kind]["settings"], "source_root": str(ROOT),
              "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).split("\n")[:2],
              "built_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
              "sources": sources, "products": built}
    (products / RECORD).write_text(json.dumps(record, indent=1, sort_keys=True) + "\n")
    print(json.dumps(identity(record), indent=2))
    return 0


def identity(record):
    """What a result keeps to say which build it tested."""
    return {"kind": record["kind"], "configuration": record["configuration"], "settings": record["settings"],
            "sha256": combined_hash(record["products"]), "source_sha256": combined_hash(record["sources"]),
            "xcode": record["xcode"], "built_at": record["built_at"]}


def check(kind, derived, plans=PLANS):
    """The identity of the finished build in `derived`, or UnusableBuild with the reason."""
    derived = Path(derived).resolve()
    products = products_folder(derived)
    try:
        return identity(checked_record(kind, products, plans))
    except UnusableBuild as error:
        raise UnusableBuild(f"The finished {kind} build in {derived} cannot be used: {error}") from error


def checked_record(kind, products, plans):
    try:
        record = json.loads((products / RECORD).read_text())
        sources, built = dict(record["sources"]), dict(record["products"])
        root = Path(record["source_root"])
        identity(record)
    except FileNotFoundError as error:
        raise UnusableBuild(f"there is no Build/Products/{RECORD}; make the build with "
                            f"python3 ci/finished_build.py make --kind {kind} --derived-data <folder>") from error
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise UnusableBuild(f"Build/Products/{RECORD} is unreadable ({error!r})") from error
    expected = {"version": 1, "kind": kind, "configuration": KINDS[kind]["configuration"],
                "settings": KINDS[kind]["settings"]}
    for key, value in expected.items():
        if record.get(key) != value:
            raise UnusableBuild(f"its {key} is {record.get(key)}, not {value}")
    changed = differences(built, product_hashes(products, KINDS[kind]["configuration"]))
    if changed:
        raise UnusableBuild(f"its files are not the ones that were built: {changed}")
    check_products(products, kind, plans)
    changed = differences(sources, source_hashes())
    if changed:
        raise UnusableBuild(f"it was not made from the current sources, which differ in {changed}")
    if not root.is_dir() or not root.samefile(ROOT):
        raise UnusableBuild(f"its tests read their fixtures from {root}, which is not this checkout; "
                            f"link it: ln -sfn {ROOT} {root}")
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["make", "check"])
    parser.add_argument("--kind", choices=list(KINDS), required=True)
    parser.add_argument("--derived-data", type=Path, required=True)
    parser.add_argument("--plan", action="append", choices=PLANS, help="check only for these test plans (default: all)")
    args = parser.parse_args()
    try:
        if args.action == "make":
            return make(args.kind, args.derived_data)
        print(json.dumps(check(args.kind, args.derived_data, args.plan or PLANS), indent=2))
        return 0
    except UnusableBuild as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
