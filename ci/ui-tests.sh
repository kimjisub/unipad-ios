#!/bin/zsh
# Runs the whole unipadUITests target on one iOS simulator and reports a single
# result line. Skipped tests count as failures: a check whose fixture or
# hardware bridge is missing has not verified anything.
#
#   ci/ui-tests.sh <simulator-udid> [-only-testing:unipadUITests/<Class> ...]
#
# Without test selections every UI test runs. Pass selections to split a long
# run into parts; together the parts must name every test class.
# `-testPlan ReleaseFeatures` runs the release basic-feature checks (unit and UI);
# with UNIPAD_UI_TEST_CONFIGURATION=Release they run against a Release build that
# compiles in only the test fixtures (README, "Release feature checks").
# UNIPAD_UI_TEST_REUSE_BUILD=1 builds nothing and tests the finished build in
# $UNIPAD_UI_TEST_DERIVED_DATA (README, "Testing a finished build"); build.json keeps its hash.
# Results go to $UNIPAD_UI_TEST_OUTPUT (default build/ui-tests): ui-tests.log,
# UITests.xcresult and summary.json. The last line printed is
#   UI tests: <passed> passed, <failed> failed, <skipped> skipped; <total> total; exit <code>
# or, when no test ran, "UI tests: not started ..." with a non-zero exit (75: try again later).
set -u

if (( $# < 1 )); then
  print -u2 "usage: ci/ui-tests.sh <simulator-udid> [-only-testing:unipadUITests/<Class> ...]"
  exit 64
fi
udid=$1
shift
selection=("$@")
(( ${#selection} )) || selection=(-only-testing:unipadUITests)
# Checks this script cannot set up. They are left out by name, not skipped, so any
# skip that remains still fails the run. Run them as their notes say.
not_run=(
  # Needs the managed external recorder: run ci/audio_output_check.py separately.
  -skip-testing:unipadUITests/AudioOutputUITests
  # Needs the virtual MIDI device: run ci/virtual_launchpad_roundtrip.py.
  -skip-testing:unipadUITests/VirtualLaunchpadRoundTripUITests
  # Needs virtual MIDI devices: run ci/midi-input-tests.sh with unipadUITests/VirtualMidiPlayScreenUITests.
  -skip-testing:unipadUITests/VirtualMidiPlayScreenUITests
  # Needs the same devices: run ci/midi-input-tests.sh with unipadUITests/VirtualMidiConnectionStatusUITests.
  -skip-testing:unipadUITests/VirtualMidiConnectionStatusUITests
  # The release plan selects this suite's parent; it needs the same devices: run ci/midi-input-tests.sh.
  -skip-testing:unipadTests/PlayUsageRecordTests/MidiDeviceSelectionTests
  # The one test of this suite that needs those devices; the rest run without them.
  "-skip-testing:unipadTests/PlayUsageRecordTests/MidiInputPathTests/virtualDeviceReportsAFailedCommand()"
  # Needs a fresh install for the notification permission: see "Notification simulator check" in README.md.
  -skip-testing:unipadUITests/NotificationRoundTripUITests
  # Needs a real sample pack installed and named in UNIPAD_LED_TIMING_VISUAL_PACK.
  -skip-testing:unipadUITests/LedAutoplayUITests
  # Needs the unchanged real-pack archive named in UNIPAD_PRACTICE_ARCHIVE.
  -skip-testing:unipadUITests/StepPracticeRealPackUITests
  # Downloads from the real store over the network; this script answers from fixtures.
  -skip-testing:unipadUITests/StoreDownloadTests/testDownloadingAStorePackInstallsIt
  # Requires the local demo Firebase emulators; see "Store download completion accounting".
  -skip-testing:unipadUITests/StoreDownloadAccountingUITests
)
# The iPad release command runs the same screens plus the window/pointer checks.
if [[ ${UNIPAD_UI_TEST_DEVICE:-iphone} != ipad ]]; then
  not_run+=(
  # Pointer input exists only on iPad; use ci/release_checks.py --device ipad.
  -skip-testing:unipadUITests/PlayInputEdgeUITests/testPointerClicksDragsAndChangesChain
  # Only an upright iPad window has a safe area shorter than the status bar; use the iPad release command.
  -skip-testing:unipadUITests/StoreBackButtonStatusBarTests
  # Only an iPad window can be resized; use the iPad release command.
  -skip-testing:unipadUITests/WindowControlsBackButtonTests
  )
fi

configuration=${UNIPAD_UI_TEST_CONFIGURATION:-Debug}
fixture_settings=()
[[ $configuration == Release ]] && fixture_settings=(UNIPAD_TEST_CONDITIONS=UNIPAD_RELEASE_TESTS ENABLE_TESTABILITY=YES)

cd ${0:A:h:h}
output=${UNIPAD_UI_TEST_OUTPUT:-build/ui-tests}
mkdir -p $output
output=${output:A}
derived=${UNIPAD_UI_TEST_DERIVED_DATA:-$output/DerivedData}
rm -rf $output/UITests.xcresult $output/summary.json $output/build.json

# Before anything touches the simulator: a build that is not this checkout's proves nothing.
action=test
if [[ ${UNIPAD_UI_TEST_REUSE_BUILD:-} == 1 ]]; then
  action=test-without-building
  kind=debug plan=AllTests
  [[ $configuration == Release ]] && kind=release
  at=${selection[(I)-testPlan]}
  (( at )) && plan=${selection[$((at + 1))]}
  if ! python3 ci/finished_build.py check --kind $kind --derived-data $derived --plan $plan >$output/build.json; then
    rm -f $output/build.json
    print "UI tests: not started, the finished build cannot be used; exit 1"
    exit 1
  fi
fi

# Each test launch gets its own library and generated packs (see ReleaseTestSupport).
# Clear what earlier runs left on this simulator: only the test-owned folders, after
# unlocking a deletion fixture a crashed test may have left immutable.
if container=$(xcrun simctl get_app_container $udid kim.jisub.unipad data 2>/dev/null) \
    && [[ -d $container/Documents ]]; then
  for leftover in $container/Documents/ReleaseTests $container/Documents/00-ReleaseTestImports; do
    [[ -e $leftover ]] || continue
    chflags -R nouchg $leftover && rm -rf $leftover
  done
fi

# Picker tests must find their files past other folders named like the app, which shared
# simulators often show; this one sorts first in On My iPhone (ci/same-name-folder.sh).
ci/same-name-folder.sh add $udid || exit 1
trap "ci/same-name-folder.sh remove $udid" EXIT
trap 'exit 130' INT TERM HUP

export TEST_RUNNER_UNIPAD_RELEASE_SUITE=1
ci/host-keys.sh $udid $derived $action \
  -project unipad.xcodeproj -scheme unipad -configuration $configuration \
  -onlyUsePackageVersionsFromResolvedFile \
  $selection $not_run \
  -resultBundlePath $output/UITests.xcresult \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO $fixture_settings \
  UNIPAD_WARNINGS_AS_ERRORS=YES >$output/ui-tests.log 2>&1
xcodebuild_exit=$?

if (( xcodebuild_exit == 75 )) && [[ ! -e $output/UITests.xcresult ]]; then
  # EX_TEMPFAIL: something in front of xcodebuild asked to try again later, so nothing was
  # tested. That is neither a pass nor a failed test.
  counts="UI tests: not started, try again later (see $output/ui-tests.log)"
  code=75
elif xcrun xcresulttool get test-results summary --path $output/UITests.xcresult --compact \
    >$output/summary.json 2>>$output/ui-tests.log \
    && counts=$(python3 ci/check_ui_results.py $output/summary.json 2>/dev/null); then
  code=0
else
  counts=$(python3 ci/check_ui_results.py $output/summary.json 2>/dev/null | head -1)
  [[ -n $counts ]] || counts="UI tests: no complete result (see $output/ui-tests.log)"
  code=1
fi
(( xcodebuild_exit == 0 )) || code=$xcodebuild_exit
print "$counts; exit $code"
exit $code
