"""Record what the machine and its busiest processes are doing when a CI step stalls.

GitHub ends a job at its time limit before the steps that save evidence finish, and an
overloaded runner keeps no job log either. A step that stops itself before that limit calls
this first, so the saved files show where it was stuck: the machine's memory, swap and disk,
every process, a short stack sample of each stuck process, and the host's and the
simulator's logs.

Every command has its own time limit and all of them share one budget, because the machine
being examined may be the reason the step stalled. A command that runs out of time is
written down as such and the rest still run.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import time
from pathlib import Path

BUDGET = 90.0
SAMPLE_SECONDS = 3
SAMPLE_LIMIT = 6
# xcodebuild and simctl drive the step; CoreSimulatorService boots and runs simulators;
# the test host is the app (unit tests are hosted by it) or xctest.
SAMPLED = re.compile(r'(^|/)(xcodebuild|simctl|CoreSimulatorService|xctest)( |$)'
                     r'|/unipad\.app/unipad( |$)')
HOST_LOG = ('subsystem BEGINSWITH "com.apple.CoreSimulator" OR process == "CoreSimulatorService"'
            ' OR process == "simctl" OR process == "xcodebuild"')
SIMULATOR_LOG = ('process == "runningboardd" OR process == "testmanagerd" OR process == "SpringBoard"'
                 ' OR process CONTAINS "unipad" OR process == "launchd_sim"')


class Collector:
    """Runs evidence commands into files under one shared time budget."""

    def __init__(self, directory, budget=BUDGET, run=subprocess.run, clock=time.monotonic):
        self.directory = Path(directory)
        self.directory.mkdir(parents=True, exist_ok=True)
        self.run = run
        self.clock = clock
        self.ends = clock() + budget
        self.index = self.directory / 'index.txt'

    def note(self, line):
        with self.index.open('a') as index:
            index.write(line + '\n')

    def command(self, name, command, limit):
        left = self.ends - self.clock()
        if left <= 1:
            self.note(f'{name}: skipped, evidence budget used up')
            return None
        limit = min(limit, left)
        started = self.clock()
        try:
            result = self.run(command, capture_output=True, text=True, timeout=limit)
        except subprocess.TimeoutExpired as expired:
            output = expired.stdout or ''
            output = output.decode(errors='replace') if isinstance(output, bytes) else output
            (self.directory / name).write_text(output)
            self.note(f'{name}: did not finish within {limit:.0f} s: {" ".join(command)}')
            return None
        except OSError as error:
            self.note(f'{name}: could not run {command[0]}: {error}')
            return None
        (self.directory / name).write_text(result.stdout + result.stderr)
        self.note(f'{name}: exit {result.returncode} after {self.clock() - started:.0f} s')
        return result


def stuck_processes(listing, own_pid=os.getpid()):
    """Pids and names of the processes worth sampling, from `ps -axo pid=,command=`."""
    found = []
    for line in listing.splitlines():
        pid, _, command = line.strip().partition(' ')
        if not pid.isdigit() or int(pid) == own_pid:
            continue
        executable = command.strip().split(' -', 1)[0]
        match = SAMPLED.search(executable + ' ')
        if match:
            name = match.group(2) or 'unipad'
            found.append((int(pid), name))
    return found[:SAMPLE_LIMIT]


def collect(directory, reason, udid=None, budget=BUDGET, run=subprocess.run,
            clock=time.monotonic):
    """Write the evidence files and return the directory."""
    collector = Collector(directory, budget, run, clock)
    collector.note(f'{time.strftime("%Y-%m-%dT%H:%M:%S%z")} {reason}')
    collector.command('machine-load.txt', ['uptime'], 10)
    collector.command('machine-swap.txt', ['sysctl', 'vm.swapusage'], 10)
    collector.command('machine-memory.txt', ['vm_stat'], 10)
    disks = ['df', '-h', '/']
    if os.environ.get('RUNNER_TEMP'):
        disks.append(os.environ['RUNNER_TEMP'])
    collector.command('machine-disk.txt', disks, 10)
    listing = collector.command(
        'processes.txt', ['ps', '-axo', 'pid,ppid,stat,etime,time,%cpu,rss,command'], 20)
    if listing is not None:
        names = collector.command('process-names.txt', ['ps', '-axo', 'pid=,command='], 20)
        for pid, name in stuck_processes(names.stdout if names else ''):
            collector.command(f'sample-{name}-{pid}.txt',
                              ['sample', str(pid), str(SAMPLE_SECONDS), '-mayDie'], 20)
    collector.command('simulators.txt', ['xcrun', 'simctl', 'list', 'devices'], 20)
    collector.command('host-log.txt', ['log', 'show', '--last', '15m', '--style', 'compact',
                                       '--predicate', HOST_LOG], 30)
    if udid:
        collector.command('simulator-log.txt',
                          ['xcrun', 'simctl', 'spawn', udid, 'log', 'show', '--last', '15m',
                           '--style', 'compact', '--predicate', SIMULATOR_LOG], 30)
    return collector.directory


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory')
    parser.add_argument('--reason', required=True)
    parser.add_argument('--simulator', help='UDID of the simulator whose log to keep')
    args = parser.parse_args()
    print(f'Stall evidence saved to {collect(args.directory, args.reason, args.simulator)}')


if __name__ == '__main__':
    main()
