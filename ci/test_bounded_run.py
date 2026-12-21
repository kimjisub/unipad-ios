"""A stalled command must end by its deadline and leave evidence, not run into the job limit."""
from pathlib import Path
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

import bounded_run
import limited_run
import stall_evidence

# Ignores SIGINT like a test host that no longer answers, and records its own pid.
STUCK = '''
import os, signal, sys, time
signal.signal(signal.SIGINT, signal.SIG_IGN)
open(sys.argv[1], 'w').write(str(os.getpid()))
time.sleep(600)
'''
# Ends cleanly on SIGINT, like xcodebuild closing its result bundle.
INTERRUPTIBLE = '''
import signal, sys, time
signal.signal(signal.SIGINT, lambda *_: sys.exit(65))
time.sleep(600)
'''


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


class BoundedRunTests(unittest.TestCase):
    def setUp(self):
        self.directory = Path(tempfile.mkdtemp())
        self.collected = []

    def collect(self, evidence, reason, udid):
        self.collected.append((Path(evidence), reason, udid))

    def run_command(self, command, left, **kwargs):
        with mock.patch('sys.stdout'):
            return bounded_run.run(command, left, self.directory / 'stall', 'Unit tests stalled',
                                   'UDID', collect=self.collect, **kwargs)

    def test_a_stuck_command_ends_at_its_deadline_with_evidence(self):
        pid_file = self.directory / 'pid'
        started = time.monotonic()
        status = self.run_command([sys.executable, '-c', STUCK, str(pid_file)], 1.0,
                                  interrupt_grace=0.5, terminate_grace=0.5)
        elapsed = time.monotonic() - started
        self.assertEqual(status, bounded_run.TIMED_OUT)
        self.assertLess(elapsed, 10, 'the command ran on past its deadline')
        self.assertEqual(self.collected,
                         [(self.directory / 'stall', 'Unit tests stalled', 'UDID')])
        pid = int(pid_file.read_text())
        self.assertFalse(alive(pid), 'the stuck command was left running')

    def test_sigint_comes_first_so_xcodebuild_can_close_its_results(self):
        status = self.run_command([sys.executable, '-c', INTERRUPTIBLE], 0.5,
                                  interrupt_grace=5, terminate_grace=5)
        self.assertEqual(status, bounded_run.TIMED_OUT)
        self.assertEqual(len(self.collected), 1)

    def test_a_command_that_finishes_in_time_keeps_its_own_status(self):
        for code in (0, 65):
            with self.subTest(code=code):
                status = self.run_command([sys.executable, '-c', f'raise SystemExit({code})'], 30)
                self.assertEqual(status, code)
        self.assertEqual(self.collected, [])

    def test_resources_are_recorded_while_the_command_runs(self):
        self.run_command([sys.executable, '-c', 'import time; time.sleep(1.2)'], 30,
                         resource_interval=0.5)
        lines = (self.directory / 'stall' / 'resources.log').read_text().splitlines()
        self.assertGreaterEqual(len(lines), 2)
        self.assertRegex(lines[0], r'^0 s: load [0-9.]+ [0-9.]+ [0-9.]+; swap .+; free disk [0-9.]+ GB$')

    def test_the_deadline_counts_from_the_job_start(self):
        self.assertEqual(bounded_run.deadline_left(1000.0, 1500, 2200.0), 300.0)
        self.assertLess(bounded_run.deadline_left(1000.0, 1500, 2600.0), 0)

    def test_the_command_line_reports_the_deadline(self):
        stall = self.directory / 'cli'
        started = str(time.time() - 1500 + 1)
        with mock.patch.object(stall_evidence, 'collect') as collect:
            with mock.patch.object(sys, 'argv', [
                    'bounded_run.py', '--name', 'Unit tests', '--job-started', started,
                    '--deadline', '1500', '--evidence', str(stall), '--simulator', 'UDID', '--',
                    sys.executable, '-c', INTERRUPTIBLE]), \
                    mock.patch.object(bounded_run, 'INTERRUPT_GRACE', 2), \
                    mock.patch('sys.stdout'):
                with self.assertRaises(SystemExit) as exit_:
                    bounded_run.main()
        self.assertEqual(exit_.exception.code, bounded_run.TIMED_OUT)
        reason = collect.call_args.args[1]
        self.assertEqual(reason, 'Unit tests had not finished 25 min after the job started')
        self.assertEqual(collect.call_args.args[2], 'UDID')


class Unkillable:
    """A process stuck inside the kernel: signals are sent, but it never exits."""
    pid = 4242

    def __init__(self, *_, **__):
        self.waits = []

    def kill(self):
        pass

    def wait(self, timeout=None):
        self.waits.append(timeout)
        if timeout is None:
            raise AssertionError('waited without a limit for a process that never exits')
        raise subprocess.TimeoutExpired('stuck', timeout)


class UnkillableProcessTests(unittest.TestCase):
    def test_stopping_gives_up_on_a_process_sigkill_does_not_end(self):
        process = Unkillable()
        with mock.patch.object(bounded_run.os, 'killpg') as killpg:
            self.assertIsNone(bounded_run.stop(process))
        self.assertEqual([call.args[1] for call in killpg.call_args_list],
                         [signal.SIGINT, signal.SIGTERM, signal.SIGKILL])
        self.assertEqual(process.waits, [45, 10, 10])

    def test_a_limited_command_is_left_behind_when_it_cannot_be_killed(self):
        process = Unkillable()
        with mock.patch.object(limited_run.subprocess, 'Popen', return_value=process):
            with self.assertRaises(subprocess.TimeoutExpired) as expired:
                limited_run.run(['simctl', 'bootstatus'], timeout=30)
        self.assertEqual(expired.exception.timeout, 30)
        self.assertEqual(process.waits, [30, limited_run.REAP_SECONDS])


class LimitedRunTests(unittest.TestCase):
    def test_returns_output_and_status_like_subprocess_run(self):
        command = [sys.executable, '-c',
                   'import sys; print("out"); print("err", file=sys.stderr); sys.exit(3)']
        result = limited_run.run(command, timeout=30, capture_output=True)
        self.assertEqual((result.returncode, result.stdout, result.stderr), (3, 'out\n', 'err\n'))
        with self.assertRaises(subprocess.CalledProcessError):
            limited_run.run(command, timeout=30, check=True, capture_output=True)

    def test_a_grandchild_holding_the_output_does_not_extend_the_limit(self):
        script = 'echo started; sleep 20 & sleep 20'
        started = time.monotonic()
        with self.assertRaises(subprocess.TimeoutExpired) as expired:
            limited_run.run(['/bin/sh', '-c', script], timeout=1, capture_output=True)
        self.assertLess(time.monotonic() - started, 10)
        self.assertEqual(expired.exception.output, 'started\n')


class StallEvidenceTests(unittest.TestCase):
    def test_samples_the_processes_that_drive_the_tests(self):
        listing = '\n'.join([
            '  101 /Applications/Xcode_27.1.app/Contents/Developer/usr/bin/xcodebuild test-without-building',
            '  102 /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/'
            'com.apple.CoreSimulator.CoreSimulatorService.xpc/Contents/MacOS/CoreSimulatorService',
            '  103 /Users/runner/Library/Developer/CoreSimulator/Devices/X/data/Containers/Bundle/'
            'Application/Y/unipad.app/unipad -XCTest',
            '  104 /usr/bin/python3 ci/bounded_run.py --name xcodebuild',
            '  105 /usr/bin/tee /tmp/unit-tests.log',
            '  106 /Applications/Xcode_27.1.app/Contents/Developer/usr/bin/simctl bootstatus X -b',
        ])
        self.assertEqual(stall_evidence.stuck_processes(listing, own_pid=1),
                         [(101, 'xcodebuild'), (102, 'CoreSimulatorService'), (103, 'unipad'),
                          (106, 'simctl')])

    def test_a_command_that_hangs_is_noted_and_the_rest_still_run(self):
        directory = Path(tempfile.mkdtemp())
        ran = []

        def run(command, **kwargs):
            ran.append(command[0])
            if command[0] == 'vm_stat':
                raise subprocess.TimeoutExpired(command, kwargs['timeout'], output='partial')
            stdout = '  7 /x/xcodebuild test\n' if command[:2] == ['ps', '-axo'] else 'ok'
            return mock.Mock(stdout=stdout, stderr='', returncode=0)

        stall_evidence.collect(directory, 'Unit tests stalled', 'UDID', run=run)
        index = (directory / 'index.txt').read_text()
        self.assertIn('Unit tests stalled', index)
        self.assertIn('machine-memory.txt: did not finish within 10 s', index)
        self.assertEqual((directory / 'machine-memory.txt').read_text(), 'partial')
        self.assertIn('sample', ran)
        self.assertEqual(ran[-2:], ['log', 'xcrun'])

    def test_all_commands_share_one_budget(self):
        directory = Path(tempfile.mkdtemp())
        now = [0.0]

        def run(command, **kwargs):
            now[0] += kwargs['timeout']
            raise subprocess.TimeoutExpired(command, kwargs['timeout'])

        stall_evidence.collect(directory, 'stalled', 'UDID', budget=25, run=run,
                               clock=lambda: now[0])
        self.assertLessEqual(now[0], 25)
        self.assertIn('skipped, evidence budget used up', (directory / 'index.txt').read_text())


if __name__ == '__main__':
    unittest.main()
