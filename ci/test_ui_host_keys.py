"""Execute the UI test script and require a working host-key bridge."""
import json
import os
import signal
from pathlib import Path
import subprocess
import tempfile
import textwrap
import time
import unittest

from finished_build import products_folder
from test_finished_build import finished


# Stands in for the key arrival probe build: writes the requested output file.
FAKE_PROBE_BUILD = ('if [ "$1" = --sdk ]; then\n'
                    '  while [ $# -gt 0 ]; do [ "$1" = -o ] && : > "$2"; shift; done; exit 0\n'
                    'fi\n')


ROOT = Path(__file__).resolve().parents[1]
NOT_RUN = [
    "-skip-testing:unipadUITests/AudioOutputUITests",
    "-skip-testing:unipadUITests/VirtualLaunchpadRoundTripUITests",
    "-skip-testing:unipadUITests/VirtualMidiPlayScreenUITests",
    "-skip-testing:unipadUITests/VirtualMidiConnectionStatusUITests",
    "-skip-testing:unipadTests/PlayUsageRecordTests/MidiDeviceSelectionTests",
    "-skip-testing:unipadTests/PlayUsageRecordTests/MidiInputPathTests/virtualDeviceReportsAFailedCommand()",
    "-skip-testing:unipadUITests/NotificationRoundTripUITests",
    "-skip-testing:unipadUITests/LedAutoplayUITests",
    "-skip-testing:unipadUITests/StepPracticeRealPackUITests",
    "-skip-testing:unipadUITests/StoreDownloadTests/testDownloadingAStorePackInstallsIt",
    "-skip-testing:unipadUITests/StoreDownloadAccountingUITests",
    "-skip-testing:unipadUITests/PlayInputEdgeUITests/testPointerClicksDragsAndChangesChain",
    "-skip-testing:unipadUITests/StoreBackButtonStatusBarTests",
    "-skip-testing:unipadUITests/WindowControlsBackButtonTests",
]


class UIHostKeysTests(unittest.TestCase):
    def key_delivery(self, exit_code, state=0, wake_exit=0):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR")) as directory:
            folder = Path(directory)
            fake = folder / "bin"
            fake.mkdir()
            programs = {
                "axe": f"#!/bin/sh\necho 'HID delivery result' >&2\nexit {exit_code}\n",
                "xcrun": "#!/bin/sh\n" + FAKE_PROBE_BUILD +
                    f"if [ \"$4\" = notifyutil ]; then echo 'com.apple.coredevice.dtuhidd.active {state}'; exit 0; fi\n" +
                    f"if [ \"$4\" = launchctl ]; then echo 'Waking HID for device='\"$3\"' target='\"$7\"; exit {wake_exit}; fi\n" +
                    "exit 99\n",
                "xcodebuild": "#!/usr/bin/env python3\n" + textwrap.dedent('''\
                    import os, pathlib, time
                    keys = pathlib.Path(os.environ['TEST_RUNNER_HOST_KEYS_DIR'])
                    (keys / 'request-probe').write_text('key 41 --duration 0.15')
                    deadline = time.monotonic() + 5
                    while not (keys / 'done-probe').exists():
                        if time.monotonic() > deadline: raise SystemExit('No host response')
                        time.sleep(0.05)
                    print('HOST_RESPONSE=' + (keys / 'done-probe').read_text().strip())
                    ''')
            }
            for name, content in programs.items():
                path = fake / name
                path.write_text(content)
                path.chmod(0o755)
            env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ['PATH'],
                       UNIPAD_TEST_TMPDIR=str(folder))
            result = subprocess.run(['ci/host-keys.sh', 'leased-device', str(folder / 'DD'), 'test'],
                                    cwd=root, env=env, capture_output=True, text=True, timeout=10)
            return result

    def voiceover_record(self, test_exit=0, log_exit=0, status_write_fails=False):
        with tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR")) as directory:
            folder = Path(directory)
            fake = folder / "bin"
            fake.mkdir()
            calls = folder / "log-arguments.json"
            sabotage = ("p = pathlib.Path(" + repr(str(folder / "results" / "voiceover-automation-collection.log"))
                        + "); p.unlink(); p.mkdir()\n") if status_write_fails else ""
            programs = {
                "axe": "#!/bin/sh\nexit 0\n",
                "xcodebuild": f"#!/bin/sh\necho 'test output'\nexit {test_exit}\n",
                "xcrun": "#!/bin/sh\n" + FAKE_PROBE_BUILD +
                    "exec python3 - \"$@\" <<'PYTHON'\n" +
                    "import json, pathlib, sys\n" +
                    f"pathlib.Path({str(calls)!r}).write_text(json.dumps(sys.argv[1:]))\n" +
                    "print('VoiceOver automation event')\n" +
                    "print('collection detail', file=sys.stderr)\n" + sabotage +
                    f"sys.exit({log_exit})\nPYTHON\n",
            }
            for name, content in programs.items():
                path = fake / name
                path.write_text(content)
                path.chmod(0o755)
            bundle = folder / "results" / "Tests.xcresult"
            env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ["PATH"],
                       UNIPAD_TEST_TMPDIR=str(folder))
            result = subprocess.run(["ci/host-keys.sh", "leased-device", str(folder / "DD"),
                                     "test", "-resultBundlePath", str(bundle)],
                                    cwd=ROOT, env=env, capture_output=True, text=True, timeout=10)
            output = bundle.parent
            record = output / "voiceover-automation.log"
            details = output / "voiceover-automation-collection.log"
            return (result, json.loads(calls.read_text()) if calls.exists() else [],
                    record.read_text() if record.exists() else None,
                    details.read_text() if details.is_file() else None)

    def test_voiceover_events_are_saved_beside_the_result_bundle(self):
        result, args, record, details = self.voiceover_record()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(record, "VoiceOver automation event\n")
        self.assertEqual(args[:5], ["simctl", "spawn", "leased-device", "log", "show"])
        self.assertIn("--start", args)
        self.assertRegex(args[args.index("--start") + 1], r"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}[+-]\d{4}$")
        self.assertIn('--info', args)
        self.assertIn('--debug', args)
        self.assertEqual(args[args.index("--predicate") + 1],
                         'subsystem == "com.apple.Accessibility" AND category == "AXVOAutomation"')
        self.assertIn("exit=0", details)

    def test_failed_test_still_saves_voiceover_events_and_keeps_its_exit(self):
        result, _, record, _ = self.voiceover_record(test_exit=65)
        self.assertEqual(result.returncode, 65)
        self.assertEqual(record, "VoiceOver automation event\n")

    def test_collection_failure_is_reported_without_hiding_the_test_result(self):
        for test_exit in (0, 65):
            with self.subTest(test_exit=test_exit):
                result, _, _, details = self.voiceover_record(test_exit=test_exit, log_exit=7)
                self.assertEqual(result.returncode, test_exit)
                self.assertIsNotNone(details)
                self.assertIn("exit=7", details)
                self.assertIn("collection detail", details)
                self.assertIn("VoiceOver automation log collection failed", result.stderr)

    def test_collection_status_write_failure_keeps_the_test_exit(self):
        for test_exit in (0, 65):
            with self.subTest(test_exit=test_exit):
                result, _, _, _ = self.voiceover_record(test_exit=test_exit, status_write_fails=True)
                self.assertEqual(result.returncode, test_exit)
                self.assertIn("Could not save VoiceOver log collection status", result.stderr)

    def test_failed_key_delivery_is_not_acknowledged_as_success(self):
        result = self.key_delivery(9)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('HOST_RESPONSE=failed', result.stdout)
        self.assertIn('HID delivery result', result.stdout + result.stderr)

    def test_successful_key_delivery_is_acknowledged_and_logged(self):
        result = self.key_delivery(0)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('HOST_RESPONSE=successful', result.stdout)
        self.assertIn('HID delivery result', result.stdout + result.stderr)

    def test_active_new_input_service_is_woken_on_the_same_device_before_delivery(self):
        result = self.key_delivery(0, state=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('HOST_RESPONSE=successful', result.stdout)
        self.assertIn('Waking HID for device=leased-device target=user/', result.stdout)
        self.assertLess(result.stdout.index('Waking HID'), result.stdout.index('HID delivery result'))

    def test_failed_service_wake_never_sends_a_key_or_reports_success(self):
        result = self.key_delivery(0, state=1, wake_exit=7)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('HOST_RESPONSE=failed', result.stdout)
        self.assertNotIn('HID delivery result', result.stdout)

    def test_unknown_input_state_is_rejected_without_sending_a_key(self):
        result = self.key_delivery(0, state=2)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('HOST_RESPONSE=failed', result.stdout)
        self.assertNotIn('HID delivery result', result.stdout)

    def test_responder_stops_when_the_runner_is_killed(self):
        self.kill_runner(probe_build=FAKE_PROBE_BUILD)

    def test_runner_killed_while_building_the_probe_leaves_nothing_behind(self):
        self.kill_runner(probe_build='[ "$1" = --sdk ] && exec sleep 30\n')

    def test_a_stop_sent_to_the_runner_group_ends_xcodebuild_and_runs_the_cleanup(self):
        # A release check stops a stage by signalling its process group, which xcodebuild is in.
        self.stop_runner(lambda started: {"xcodebuild": f"#!/bin/sh\n: >{started}\nexec sleep 30\n",
                                          "xcrun": "#!/bin/sh\n" + FAKE_PROBE_BUILD + "exit 99\n"})

    def test_a_stop_while_building_the_probe_leaves_nothing_behind(self):
        # Outside a `||` list, where `set -e` also applies inside the EXIT trap.
        self.stop_runner(lambda started: {"xcodebuild": "#!/bin/sh\nexit 99\n",
                                          "xcrun": f"#!/bin/sh\n: >{started}\nexec sleep 30\n"}, helpers_first=True)

    def test_runner_only_stop_does_not_leave_a_late_folder_creator(self):
        # Older scripts enter mktemp before a folder exists. The replacement
        # creates it in the shell, so it reaches the probe instead. Pause either
        # path, stop only the runner, then let the external command finish.
        self.stop_runner(lambda started: {
            "mktemp": "#!/usr/bin/env python3\n" + textwrap.dedent(f'''\
                import os, pathlib, time
                marker = pathlib.Path({str(started)!r})
                marker.write_text('creating')
                while not marker.with_suffix('.release').exists(): time.sleep(.01)
                os.execv('/usr/bin/mktemp', ['mktemp', *os.sys.argv[1:]])
                '''),
            "xcrun": "#!/usr/bin/env python3\n" + textwrap.dedent(f'''\
                import pathlib, time
                marker = pathlib.Path({str(started)!r})
                marker.write_text('probe')
                while not marker.with_suffix('.release').exists(): time.sleep(.01)
                '''),
            "xcodebuild": "#!/bin/sh\nexit 0\n",
        }, runner_only=True)

    def test_second_stop_during_cleanup_does_not_interrupt_removal(self):
        def programs(started):
            return {
                "xcrun": "#!/bin/sh\n" + FAKE_PROBE_BUILD + "exit 99\n",
                "xcodebuild": "#!/usr/bin/env python3\n" + textwrap.dedent(f'''\
                    import pathlib, signal, time
                    signal.signal(signal.SIGINT, signal.SIG_DFL)
                    pathlib.Path({str(started.with_suffix('.running'))!r}).touch()
                    time.sleep(30)
                    '''),
                "rm": "#!/usr/bin/env python3\n" + textwrap.dedent(f'''\
                    import os, pathlib, time
                    marker = pathlib.Path({str(started)!r})
                    marker.write_text('ready')
                    while not marker.with_suffix('.release').exists(): time.sleep(.01)
                    os.execv('/bin/rm', ['rm', *os.sys.argv[1:]])
                    '''),
            }
        self.stop_runner(programs, during_cleanup=True)

    def test_cleanup_reaps_the_responder_before_removing_its_folder(self):
        for stop in (False, True):
            with self.subTest(runner_stop=stop), \
                    tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR")) as directory:
                folder = Path(directory)
                fake = folder / "bin"
                fake.mkdir()
                programs = {
                    "axe": "#!/usr/bin/env python3\n" + textwrap.dedent('''\
                        import os, pathlib, time
                        folder = pathlib.Path(os.environ['UNIPAD_TEST_TMPDIR'])
                        (folder / 'responder').write_text(str(os.getppid()))
                        while not (folder / 'removing').exists(): time.sleep(.01)
                        '''),
                    "xcrun": "#!/bin/sh\n" + FAKE_PROBE_BUILD +
                        "if [ \"$4\" = notifyutil ]; then echo 'com.apple.coredevice.dtuhidd.active 0'; fi\n",
                    "xcodebuild": "#!/usr/bin/env python3\n" + textwrap.dedent(f'''\
                        import os, pathlib, signal, time
                        folder = pathlib.Path(os.environ['UNIPAD_TEST_TMPDIR'])
                        keys = pathlib.Path(os.environ['TEST_RUNNER_HOST_KEYS_DIR'])
                        (keys / 'request-probe').write_text('key 41')
                        deadline = time.monotonic() + 5
                        while not (folder / 'responder').exists():
                            if time.monotonic() > deadline: raise SystemExit('No active responder')
                            time.sleep(.01)
                        if {stop!r}: os.kill(os.getppid(), signal.SIGTERM)
                        raise SystemExit(7)
                        '''),
                    "rm": "#!/usr/bin/env python3\n" + textwrap.dedent('''\
                        import os, pathlib, subprocess, sys
                        if '-rf' in sys.argv:
                            folder = pathlib.Path(os.environ['UNIPAD_TEST_TMPDIR'])
                            pid = (folder / 'responder').read_text()
                            row = subprocess.run(['ps', '-p', pid, '-o', 'stat='],
                                                 capture_output=True, text=True).stdout.strip()
                            (folder / 'state-at-removal').write_text(row or 'reaped')
                            (folder / 'removing').touch()
                        os.execv('/bin/rm', ['rm', *sys.argv[1:]])
                        '''),
                }
                for name, content in programs.items():
                    path = fake / name
                    path.write_text(content)
                    path.chmod(0o755)
                env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ['PATH'],
                           UNIPAD_TEST_TMPDIR=str(folder))
                runner = subprocess.Popen(['ci/host-keys.sh', 'leased-device', str(folder / 'DD'), 'test'],
                                          cwd=ROOT, env=env, start_new_session=True,
                                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                try:
                    self.assertEqual(runner.wait(timeout=10), 143 if stop else 7)
                    self.assertEqual((folder / 'state-at-removal').read_text(), 'reaped')
                    self.assertEqual(list(folder.glob('unipad-host-keys.*')), [])
                    self.assert_group_stopped(runner.pid)
                finally:
                    try:
                        os.killpg(runner.pid, signal.SIGKILL)
                    except (ProcessLookupError, PermissionError):
                        pass
                    runner.wait(timeout=5)

    def group_helpers(self, pid):
        rows = subprocess.check_output(['ps', '-axo', 'pid=,pgid=,stat='], text=True)
        return [int(row.split()[0]) for row in rows.splitlines()
                if int(row.split()[1]) == pid and int(row.split()[0]) != pid
                and not row.split()[2].startswith('Z')]

    def assert_group_stopped(self, pid):
        deadline = time.monotonic() + 3
        while True:
            rows = subprocess.check_output(['ps', '-axo', 'pid=,pgid=,stat='], text=True)
            remaining = [row for row in rows.splitlines()
                         if int(row.split()[1]) == pid and not row.split()[2].startswith('Z')]
            if not remaining:
                return
            self.assertLess(time.monotonic(), deadline, f'helpers still running: {remaining}')
            time.sleep(.05)

    def stop_runner(self, programs, during_cleanup=False, helpers_first=False, runner_only=False):
        root = Path(__file__).resolve().parents[1]
        for sig, code in [(signal.SIGTERM, 143), (signal.SIGHUP, 129), (signal.SIGINT, 130)]:
            with self.subTest(signal=sig.name), \
                    tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR")) as directory:
                folder = Path(directory)
                fake = folder / "bin"
                fake.mkdir()
                started = folder / "started"
                # The marker is written by the shell itself: a stop that arrives
                # while the shell waits for a program such as touch can be swallowed.
                # Background shells inherit SIGINT ignored. Reset it in the fake
                # helper so SIGINT also tests cleanup after the helpers have ended.
                sleep = ("#!/usr/bin/env python3\nimport signal, sys, time\n"
                         "signal.signal(signal.SIGINT, signal.SIG_DFL)\n"
                         "time.sleep(float(sys.argv[1]))\n")
                for name, content in {"axe": "#!/bin/sh\nexit 0\n", "sleep": sleep,
                                      **programs(started)}.items():
                    path = fake / name
                    path.write_text(content)
                    path.chmod(0o755)
                env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ["PATH"],
                           UNIPAD_TEST_TMPDIR=str(folder))
                runner = subprocess.Popen(["ci/host-keys.sh", "leased-device", str(folder / "DD"), "test"],
                                          cwd=root, env=env, start_new_session=True,
                                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                try:
                    deadline = time.monotonic() + 10
                    if during_cleanup:
                        while not started.with_suffix('.running').exists():
                            self.assertLess(time.monotonic(), deadline, 'the test never started')
                            self.assertIsNone(runner.poll())
                            time.sleep(.05)
                        os.killpg(runner.pid, sig)
                    while not started.exists():
                        self.assertLess(time.monotonic(), deadline, "the program to stop never started")
                        self.assertIsNone(runner.poll())
                        time.sleep(0.05)
                    if helpers_first:
                        # Freeze the runner so the helpers are certainly gone
                        # before its EXIT trap runs, including for SIGINT.
                        os.kill(runner.pid, signal.SIGSTOP)
                        for pid in self.group_helpers(runner.pid):
                            try:
                                os.kill(pid, signal.SIGTERM)
                            except ProcessLookupError:
                                pass
                        while self.group_helpers(runner.pid):
                            self.assertLess(time.monotonic(), deadline, 'helpers did not exit')
                            time.sleep(.01)
                        os.kill(runner.pid, sig)
                        os.kill(runner.pid, signal.SIGCONT)
                    elif runner_only:
                        os.kill(runner.pid, sig)
                        # The command substitution can outlive the runner. Do
                        # not let it create its folder until cleanup has ended.
                        if started.read_text() == 'creating':
                            self.assertEqual(list(folder.glob("unipad-host-keys.*")), [])
                            runner.wait(timeout=10)
                        else:
                            keys = list(folder.glob("unipad-host-keys.*"))
                            self.assertEqual(len(keys), 1)
                            self.assertEqual(keys[0].stat().st_mode & 0o777, 0o700)
                        started.with_suffix('.release').touch()
                        runner.wait(timeout=10)
                        self.assert_group_stopped(runner.pid)
                    else:
                        os.killpg(runner.pid, sig)
                    if during_cleanup:
                        started.with_suffix('.release').touch()
                    actual_code = runner.wait(timeout=10)
                    self.assertEqual(list(folder.glob("unipad-host-keys.*")), [])
                    self.assert_group_stopped(runner.pid)
                    self.assertEqual(actual_code, code)
                finally:
                    try:
                        os.killpg(runner.pid, signal.SIGKILL)
                    except (ProcessLookupError, PermissionError):
                        pass  # macOS reports a group that has already ended either way.
                    runner.wait(timeout=5)

    def kill_runner(self, probe_build):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR")) as directory:
            folder = Path(directory)
            fake = folder / "bin"
            fake.mkdir()
            # Without axe on PATH the script downloads AXe before creating its
            # folder, which on a fresh runner can outlast the wait below.
            for name, content in {"axe": "#!/bin/sh\nexit 0\n",
                                  "xcodebuild": "#!/bin/sh\nexec sleep 30\n",
                                  "xcrun": "#!/bin/sh\n" + probe_build + "exit 99\n"}.items():
                path = fake / name
                path.write_text(content)
                path.chmod(0o755)
            env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ["PATH"],
                       UNIPAD_TEST_TMPDIR=str(folder))
            runner = subprocess.Popen(["ci/host-keys.sh", "leased-device", str(folder / "DD"), "test"],
                                      cwd=root, env=env, start_new_session=True,
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            marker = f"ci/host-keys.sh leased-device {folder}"
            try:
                deadline = time.monotonic() + 5
                while not list(folder.glob("unipad-host-keys.*")):
                    self.assertLess(time.monotonic(), deadline, "the responder directory was never created")
                    time.sleep(0.05)
                runner.kill()
                runner.wait()
                deadline = time.monotonic() + 3
                while subprocess.run(["pgrep", "-f", marker], capture_output=True).returncode == 0:
                    self.assertLess(time.monotonic(), deadline, "the key responder outlived its killed runner")
                    time.sleep(0.1)
                self.assertEqual(list(folder.glob("unipad-host-keys.*")), [])
            finally:
                try:
                    os.killpg(runner.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass

    def run_script(self, exit_code=0, summary=None, args=(), container=None, inspect=None, environment=None,
                   finished_build=None):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory(dir=os.environ.get("UNIPAD_TEST_TMPDIR")) as directory:
            folder = Path(directory)
            if container is not None:
                container = container(folder)
            fake = folder / "bin"
            fake.mkdir()
            if summary is None:
                summary = dict(totalTestCount=3, passedTests=3, failedTests=0, skippedTests=0)
            for name, content in {
                "axe": "#!/bin/sh\nexit 0\n",
                "xcodebuild": "#!/usr/bin/env python3\n" +
                    "import json, os, pathlib, sys\n" +
                    "keys = os.environ.get('TEST_RUNNER_HOST_KEYS_DIR', '')\n" +
                    "print(json.dumps({'args': sys.argv[1:], 'keysReady': bool(keys) and pathlib.Path(keys).is_dir(), " +
                    "'probeReady': bool(keys) and (pathlib.Path(keys) / 'key-arrival-probe.dylib').is_file(), " +
                    "'fixtures': os.environ.get('TEST_RUNNER_UNIPAD_RELEASE_SUITE')}))\n" +
                    "sys.exit(" + str(exit_code) + ")\n",
                "xcrun": "#!/bin/sh\n" + FAKE_PROBE_BUILD +
                    ("[ \"$1 $2 $3 $4 $5\" = 'simctl get_app_container leased-device kim.jisub.unipad data' ]"
                     f" && echo '{container}' && exit 0\n" if container else "") +
                    "[ \"$1 $2 $3 $4\" = 'xcresulttool get test-results summary' ] || exit 99\n" +
                    f"echo '{json.dumps(summary)}'\n",
            }.items():
                path = fake / name
                path.write_text(content)
                path.chmod(0o755)
            if finished_build is not None:
                derived = folder / "finished"
                finished_build(derived)
                environment = {**(environment or {}), "UNIPAD_UI_TEST_REUSE_BUILD": "1",
                               "UNIPAD_UI_TEST_DERIVED_DATA": str(derived)}
                # Every simulator and Xcode call leaves a trace, whatever becomes of its output.
                for name in ("xcodebuild", "xcrun"):
                    first, rest = (fake / name).read_text().split("\n", 1)
                    trace = f"echo '{name}' >> '{folder}/calls'\n"
                    if "python" in first:
                        trace = f"open({str(folder / 'calls')!r}, 'a').write('{name}\\n')\n"
                    (fake / name).write_text(first + "\n" + trace + rest)
            output = folder / "out"
            env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ["PATH"],
                       UNIPAD_TEST_TMPDIR=str(folder), UNIPAD_UI_TEST_OUTPUT=str(output), **(environment or {}))
            result = subprocess.run(["ci/ui-tests.sh", "leased-device", *args],
                                    cwd=root, env=env, capture_output=True, text=True, timeout=15)
            self.build = json.loads((output / "build.json").read_text()) if (output / "build.json").exists() else None
            self.calls = (folder / "calls").read_text().split() if (folder / "calls").exists() else []
            if not (output / "ui-tests.log").exists():
                return result, None
            log = (output / "ui-tests.log").read_text()
            probe = next(json.loads(line) for line in log.splitlines() if line.startswith("{"))
            if inspect:
                inspect(container)
            return result, probe

    def test_leftover_test_libraries_are_cleared_and_user_files_kept(self):
        def make_container(folder):
            documents = folder / "container" / "Documents"
            locked = documents / "ReleaseTests" / "old-token" / "UniPack" / "Deletion"
            locked.mkdir(parents=True)
            (locked / "info").write_text("title=UI Test Pack")
            (documents / "00-ReleaseTestImports").mkdir()
            (documents / "00-ReleaseTestImports" / "ReleaseFixture-old.zip").write_text("zip")
            (documents / "UniPack" / "Mine").mkdir(parents=True)
            subprocess.run(["chflags", "-R", "uchg", str(documents / "ReleaseTests")], check=True)
            return documents.parent

        def check(container):
            documents = container / "Documents"
            leftovers = [name for name in ("ReleaseTests", "00-ReleaseTestImports") if (documents / name).exists()]
            if leftovers:
                subprocess.run(["chflags", "-R", "nouchg", str(documents)], check=False)
            self.assertEqual(leftovers, [])
            self.assertTrue((documents / "UniPack" / "Mine").is_dir(), "the user's own packs must stay")

        result, _ = self.run_script(container=make_container, inspect=check)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_full_ui_command_passes_fixtures_and_host_key_bridge_to_same_device(self):
        result, probe = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(probe["keysReady"], "hardware-key UI checks must receive a live host responder directory")
        self.assertTrue(probe["probeReady"], "hardware-key UI checks must receive the key arrival probe")
        self.assertEqual(probe["fixtures"], "1")
        self.assertIn("-only-testing:unipadUITests", probe["args"])
        self.assertIn("UNIPAD_WARNINGS_AS_ERRORS=YES", probe["args"])
        self.assertEqual([arg for arg in probe["args"] if arg.startswith("-skip-testing:")], NOT_RUN)
        self.assertIn("id=leased-device", probe["args"])
        self.assertEqual(result.stdout.strip().splitlines()[-1],
                         "UI tests: 3 passed, 0 failed, 0 skipped; 3 total; exit 0")

    def test_every_check_left_out_still_exists_and_has_a_reason(self):
        script = (ROOT / "ci/ui-tests.sh").read_text().splitlines()
        for entry in NOT_RUN:
            index = next(i for i, line in enumerate(script) if line.strip().strip('"') == entry)
            self.assertTrue(script[index - 1].strip().startswith("#"), f"{entry} needs a reason above it")
            target, *path = entry.removeprefix("-skip-testing:").split("/")
            # Unit test suites are named through the parent suite that holds them.
            suite, *method = path[1:] if target == "unipadTests" else path
            source = (ROOT / target / f"{suite}.swift").read_text()
            self.assertRegex(source, rf"\b(?:class|struct) {suite}\b")
            if method:
                self.assertIn(f"func {method[0].removesuffix('()')}(", source)

    def test_selected_classes_replace_the_whole_target(self):
        result, probe = self.run_script(args=["-only-testing:unipadUITests/PackWarningUITests"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("-only-testing:unipadUITests/PackWarningUITests", probe["args"])
        self.assertNotIn("-only-testing:unipadUITests", probe["args"])

    def test_full_ui_command_builds_debug_without_extra_conditions(self):
        result, probe = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        configuration = probe["args"].index("-configuration")
        self.assertEqual(probe["args"][configuration + 1], "Debug")
        self.assertFalse([arg for arg in probe["args"] if arg.startswith(("UNIPAD_TEST_CONDITIONS=", "ENABLE_TESTABILITY="))])

    def test_release_feature_plan_runs_on_a_release_build_with_fixtures(self):
        result, probe = self.run_script(args=["-testPlan", "ReleaseFeatures"],
                                        environment={"UNIPAD_UI_TEST_CONFIGURATION": "Release"})
        self.assertEqual(result.returncode, 0, result.stderr)
        args = probe["args"]
        self.assertEqual(args[args.index("-configuration") + 1], "Release")
        self.assertEqual(args[args.index("-testPlan") + 1], "ReleaseFeatures")
        self.assertNotIn("-only-testing:unipadUITests", args)
        self.assertIn("UNIPAD_TEST_CONDITIONS=UNIPAD_RELEASE_TESTS", args)
        self.assertIn("ENABLE_TESTABILITY=YES", args)
        self.assertEqual(probe["fixtures"], "1")

    def test_ipad_release_run_keeps_pointer_and_window_checks(self):
        result, probe = self.run_script(args=["-testPlan", "IPadReleaseFeatures"],
                                        environment={"UNIPAD_UI_TEST_DEVICE": "ipad"})
        self.assertEqual(result.returncode, 0, result.stderr)
        skipped = [arg for arg in probe["args"] if arg.startswith("-skip-testing:")]
        self.assertEqual(skipped, NOT_RUN[:-3])

    def test_caller_can_reuse_one_derived_data_folder(self):
        result, probe = self.run_script(environment={"UNIPAD_UI_TEST_DERIVED_DATA": "/caller/derived-data"})
        self.assertEqual(result.returncode, 0, result.stderr)
        args = probe["args"]
        self.assertEqual(args[args.index("-derivedDataPath") + 1], "/caller/derived-data")

    def test_without_a_finished_build_the_command_builds_as_before(self):
        result, probe = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(probe["args"][0], "test")
        self.assertIsNone(self.build)

    def test_a_finished_build_is_tested_without_building_and_its_hash_is_kept(self):
        for kind, plan, environment in [("debug", None, {}),
                                        ("release", "ReleaseFeatures", {"UNIPAD_UI_TEST_CONFIGURATION": "Release"}),
                                        ("release", "IPadReleaseFeatures", {"UNIPAD_UI_TEST_CONFIGURATION": "Release",
                                                                           "UNIPAD_UI_TEST_DEVICE": "ipad"})]:
            args = ["-testPlan", plan] if plan else []
            with self.subTest(kind=kind, plan=plan):
                _, built = self.run_script(args=args, environment=environment)
                result, probe = self.run_script(args=args, environment=environment,
                                                finished_build=lambda derived: finished(kind, derived))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(probe["args"][0], "test-without-building")
                # Only the action (and the caller's folders) may differ from a run that builds.
                paths = ("/", "id=")
                self.assertEqual([arg for arg in probe["args"][1:] if not arg.startswith(paths)],
                                 [arg for arg in built["args"][1:] if not arg.startswith(paths)])
                self.assertEqual(self.build["kind"], kind)
                self.assertRegex(self.build["sha256"], r"^[0-9a-f]{64}$")

    def test_an_unusable_finished_build_stops_before_the_simulator_is_touched(self):
        def without_plan(derived):
            finished("release", derived)
            next(products_folder(derived).glob("unipad_ReleaseFeatures_*")).unlink()

        for name, build, reason in [("missing", lambda derived: None, "there is no Build/Products"),
                                    ("wrong kind", lambda derived: finished("debug", derived), "its kind is debug"),
                                    ("lost plan", without_plan, "ReleaseFeatures")]:
            with self.subTest(name):
                result, probe = self.run_script(args=["-testPlan", "ReleaseFeatures"], finished_build=build,
                                                environment={"UNIPAD_UI_TEST_CONFIGURATION": "Release"})
                self.assertEqual(result.returncode, 1)
                self.assertIn(reason, result.stderr)
                self.assertEqual(result.stdout.strip().splitlines()[-1],
                                 "UI tests: not started, the finished build cannot be used; exit 1")
                self.assertEqual((probe, self.calls, self.build), (None, [], None))

    def test_a_finished_build_does_not_hide_failed_or_skipped_tests(self):
        for code, summary, expected in [
                (65, dict(totalTestCount=3, passedTests=2, failedTests=1, skippedTests=0), 65),
                (0, dict(totalTestCount=3, passedTests=2, failedTests=0, skippedTests=1), 1),
                (0, dict(totalTestCount=0, passedTests=0, failedTests=0, skippedTests=0), 1)]:
            with self.subTest(summary=summary):
                result, _ = self.run_script(exit_code=code, summary=summary,
                                            finished_build=lambda derived: finished("debug", derived))
                self.assertEqual(result.returncode, expected)

    def test_a_run_told_to_try_again_later_is_neither_passed_nor_failed(self):
        result, _ = self.run_script(exit_code=75)
        self.assertEqual(result.returncode, 75)
        last = result.stdout.strip().splitlines()[-1]
        self.assertTrue(last.startswith("UI tests: not started, try again later"), last)
        self.assertTrue(last.endswith("exit 75"), last)

    def test_skipped_test_fails_the_run_even_when_xcodebuild_succeeds(self):
        result, _ = self.run_script(summary=dict(totalTestCount=3, passedTests=2, failedTests=0, skippedTests=1))
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout.strip().splitlines()[-1],
                         "UI tests: 2 passed, 0 failed, 1 skipped; 3 total; exit 1")

    def test_failed_ui_command_keeps_its_exit_code(self):
        result, _ = self.run_script(exit_code=65,
                                    summary=dict(totalTestCount=3, passedTests=2, failedTests=1, skippedTests=0))
        self.assertEqual(result.returncode, 65)
        self.assertEqual(result.stdout.strip().splitlines()[-1],
                         "UI tests: 2 passed, 1 failed, 0 skipped; 3 total; exit 65")


if __name__ == "__main__":
    unittest.main()
