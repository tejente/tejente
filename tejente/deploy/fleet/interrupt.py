#!/usr/bin/env python3
"""Runs a command as the foreground of its own session, with the standard input of this one, and sends a signal to
its whole process group once a file or a non-empty directory is there: what Ctrl-C or a closed terminal do, for the
tests of tejente-fleet.

    interrupt.py <INT|TERM|HUP|QUIT> <path to wait for> <command>...

With HUP what the command writes has no reader any more when the signal arrives, as with a terminal that closed.
Prints the output and then `exit <status>`. Only the group that it made is signalled.
"""

import os
import resource
import signal
import subprocess
import sys
import time

name, marker, command = sys.argv[1], sys.argv[2], sys.argv[3:]


def foreground():
    os.setsid()
    # QUIT dumps core: nothing is written
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    for number in (signal.SIGINT, signal.SIGHUP, signal.SIGPIPE, signal.SIGTERM, signal.SIGQUIT):
        signal.signal(number, signal.SIG_DFL)


def there():
    return os.path.isfile(marker) or (os.path.isdir(marker) and bool(os.listdir(marker)))


read = sys.stdin.buffer.read()
with open(marker + ".output", "w+b") as output:
    hang_up = name == "HUP"
    target = subprocess.PIPE if hang_up else output
    process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=target, stderr=target, preexec_fn=foreground)
    process.stdin.write(read)
    process.stdin.close()
    for _ in range(600):
        if there() or process.poll() is not None:
            break
        time.sleep(0.1)
    if process.poll() is None:
        time.sleep(0.2)
        if hang_up:
            process.stdout.close()
            process.stderr.close()
        os.killpg(process.pid, getattr(signal, "SIG" + name))
    try:
        process.wait(timeout=60)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait()
    output.seek(0)
    sys.stdout.write(output.read().decode(errors="replace"))
print("exit %d" % process.returncode)
