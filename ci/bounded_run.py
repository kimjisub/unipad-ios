"""Run a command that must end by a deadline counted from the job's start.

When a job reaches its time limit GitHub cancels it, and on an overloaded runner the
steps that save evidence never finish and no job log is kept, so a stall leaves nothing
to read. A command started through this script is stopped at its own deadline instead,
early enough for those steps to run. Before stopping it, the script records what the
machine and the stuck processes were doing (stall_evidence.py).

Stopping sends SIGINT to the command's process group first, which lets xcodebuild close
its result bundle, then SIGTERM and SIGKILL. A command stopped at its deadline makes the
script exit with 124 and a line that says so; otherwise its own exit status is returned.

While the command runs, one line per minute in resources.log records the load average,
swap use and free disk space, so a slow run that still finishes shows whether the machine
was short of something.
"""
from __future__ import annotations

import argparse
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

import limited_run
import stall_evidence

TIMED_OUT = 124
INTERRUPT_GRACE = 45.0
TERMINATE_GRACE = 10.0
KILL_GRACE = 10.0
RESOURCE_INTERVAL = 60.0


def deadline_left(job_started, deadline, now):
    return job_started + deadline - now


def resource_line(elapsed, run=limited_run.run):
    try:
        swap = run(['sysctl', '-n', 'vm.swapusage'], capture_output=True, timeout=5).stdout.strip()
    except (subprocess.TimeoutExpired, OSError):
        swap = 'not read within 5 s'
    disk = shutil.disk_usage(os.environ.get('RUNNER_TEMP', '/'))
    load = ' '.join(f'{value:.1f}' for value in os.getloadavg())
    return (f'{elapsed:.0f} s: load {load}; swap {swap}; '
            f'free disk {disk.free / 1e9:.1f} GB\n')


def stop(process, interrupt_grace=INTERRUPT_GRACE, terminate_grace=TERMINATE_GRACE):
    """Stop the command's whole process group, most gently first. Returns the signal that
    ended it, or None when it did not exit even after SIGKILL: a process stuck inside the
    kernel cannot be killed, and waiting for it would use up the rest of the job."""
    for signum, grace in ((signal.SIGINT, interrupt_grace),
                          (signal.SIGTERM, terminate_grace),
                          (signal.SIGKILL, KILL_GRACE)):
        try:
            os.killpg(process.pid, signum)
        except ProcessLookupError:
            return signum
        try:
            process.wait(timeout=grace)
            return signum
        except subprocess.TimeoutExpired:
            continue
    return None


def run(command, left, evidence, reason, udid=None, collect=None, interrupt_grace=None,
        terminate_grace=None, resource_interval=RESOURCE_INTERVAL, clock=time.monotonic):
    collect = collect or stall_evidence.collect
    interrupt_grace = INTERRUPT_GRACE if interrupt_grace is None else interrupt_grace
    terminate_grace = TERMINATE_GRACE if terminate_grace is None else terminate_grace
    evidence = Path(evidence)
    evidence.mkdir(parents=True, exist_ok=True)
    started = clock()
    process = subprocess.Popen(command, start_new_session=True)
    next_resources = started
    with (evidence / 'resources.log').open('a') as resources:
        while True:
            now = clock()
            if now >= next_resources:
                resources.write(resource_line(now - started))
                resources.flush()
                next_resources = now + resource_interval
            remaining = started + left - now
            if remaining <= 0:
                break
            try:
                return process.wait(timeout=min(remaining, max(0.0, next_resources - now)))
            except subprocess.TimeoutExpired:
                continue
    print(f'{reason}; recording what was running, then stopping it', flush=True)
    collect(evidence, reason, udid)
    ended_by = stop(process, interrupt_grace, terminate_grace)
    outcome = (f'stopped with {ended_by.name}' if ended_by is not None
               else 'still running after SIGKILL, left behind')
    print(f'{reason}: {outcome}; evidence in {evidence}', flush=True)
    return TIMED_OUT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--job-started', type=float, required=True,
                        help='Unix time the job started')
    parser.add_argument('--deadline', type=float, required=True,
                        help='seconds after the job started by which the command must end')
    parser.add_argument('--evidence', required=True, help='directory for stall evidence')
    parser.add_argument('--simulator', help='UDID of the simulator the command uses')
    parser.add_argument('--name', default='The command', help='what the command is, for messages')
    parser.add_argument('command', nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ['--'] else args.command
    if not command:
        parser.error('a command is required after --')
    left = deadline_left(args.job_started, args.deadline, time.time())
    reason = f'{args.name} had not finished {args.deadline / 60:g} min after the job started'
    sys.exit(run(command, left, args.evidence, reason, args.simulator))


if __name__ == '__main__':
    main()
