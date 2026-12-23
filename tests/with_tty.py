"""Run a command in a pseudo-terminal and answer its prompts.

Usage: with_tty.py PASSPHRASE COMMAND [ARGS...]

age reads passphrases from the terminal only, so piping them does not work.
Every prompt containing "passphrase" and ending with ":" is answered with
PASSPHRASE; "Press any key" is answered with a space. The output is copied to
stdout and the exit code is the one of the command.
"""
import os
import pty
import re
import signal
import sys


def main():
    """Fork the command on a new terminal and drive it until it ends."""
    # A missed prompt would block forever: fail the test instead.
    signal.alarm(15)
    passphrase, command = sys.argv[1], sys.argv[2:]
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp(command[0], command)

    pending = b""  # output since the last answer: a prompt is answered once
    while True:
        try:
            data = os.read(fd, 4096)
        except OSError:  # Linux reports the end of a terminal as an I/O error
            break
        if not data:
            break
        sys.stdout.buffer.write(data)
        sys.stdout.flush()  # keep the transcript if the alarm fires
        pending += data
        # Only the current line counts. age moves the cursor with escape codes
        # placed before or after a prompt, so they are removed first.
        line = re.sub(rb"\x1b\[[0-9;]*[A-Za-z]", b"", pending)
        line = line.rsplit(b"\n", 1)[-1].rstrip()
        if b"passphrase" in line.lower() and line.endswith(b":"):
            os.write(fd, passphrase.encode() + b"\r")
            pending = b""
        elif b"Press any key" in line:
            os.write(fd, b" ")
            pending = b""
    sys.stdout.flush()
    sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))


main()
