#!/usr/bin/env python3
"""Runs a command on a terminal of its own, as a person would see it, for the tests of what only a terminal asks.

    terminal.py <command...>

Answers "y" to every "(y/N)" and the password of TERMINAL_PASSWORD to every question that names one, so that it is
never in an argument. Prints what the terminal showed and ends with the status of the command.
"""
import os
import pty
import re
import select
import sys
import time

password = os.environ.pop("TERMINAL_PASSWORD")
pid, terminal = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])

shown, answered, deadline = b"", 0, time.monotonic() + 600
while time.monotonic() < deadline:
    if not select.select([terminal], [], [], 1)[0]:
        continue
    try:
        piece = os.read(terminal, 4096)
    except OSError:
        break
    if not piece:
        break
    shown += piece
    sys.stdout.buffer.write(piece)
    sys.stdout.flush()
    asked = shown[answered:]
    if re.search(rb"\(y/N\):? $", asked):
        os.write(terminal, b"y\n")
    elif re.search(rb"[Pp]assword[^\n]*: ?$", asked):
        os.write(terminal, password.encode() + b"\n")
    else:
        continue
    answered = len(shown)
else:
    sys.exit("terminal.py: the command did not end")
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
