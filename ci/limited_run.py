"""subprocess.run with a time limit that holds even when the command cannot be killed.

subprocess.run(timeout=...) kills the command at the limit and then waits for it to exit,
without a limit. A process stuck inside the kernel, as on a stalled simulator, does not exit
when killed, so that wait never ends. Here it is left behind after a few seconds. Output goes
to a file rather than a pipe, so a child that outlives the command cannot hold it open either.
"""
from __future__ import annotations

import subprocess
import tempfile

REAP_SECONDS = 2.0


def run(command, timeout=None, check=False, capture_output=False):
    """Like subprocess.run(text=True). TimeoutExpired carries the output written so far."""
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        streams = {'stdout': out, 'stderr': err} if capture_output else {}
        process = subprocess.Popen(command, **streams)

        def text(stream):
            if not capture_output:
                return None
            stream.seek(0)
            return stream.read().decode(errors='replace')

        try:
            status = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            process.kill()
            try:
                process.wait(timeout=REAP_SECONDS)
            except subprocess.TimeoutExpired:
                pass
            raise subprocess.TimeoutExpired(command, timeout, output=text(out)) from None
        except BaseException:
            process.kill()
            raise
        result = subprocess.CompletedProcess(command, status, text(out), text(err))
    if check:
        result.check_returncode()
    return result
