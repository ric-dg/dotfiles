#!/usr/bin/env python3
"""Type real key codes into an interactive shell on a pseudo-terminal and check the line it runs.

Usage: tests/keys.py zsh|bash   (uses $HOME's config; prints one line per wrong key, exit 1 if any)
A key the shell does not know leaves its tail (";3D") in the line, so the printed words differ.
"""
import os
import pty
import re
import select
import sys
import time

E = "\x1b"
# name, what is typed, what `p` (it prints its arguments) must print. forward-word stops at the start of the next word
# in zsh and at the end of this one in bash.
RIGHT = {"zsh": "one Xtwo", "bash": "oneX two"}
CASES = [
    ("Alt+Left", f"p one two{E}[1;3DX", "one Xtwo"),
    ("Alt+Right", f"p one two\x01{E}[1;3C{E}[1;3CX", RIGHT),
    ("Ctrl+Left", f"p one two{E}[1;5DX", "one Xtwo"),
    ("Ctrl+Right", f"p one two\x01{E}[1;5C{E}[1;5CX", RIGHT),
    ("Home", f"one two{E}[Hp ", "one two"),
    ("End", f"p one\x01{E}[FX", "oneX"),
    ("Delete", f"p one{E}[1;3D{E}[3~", "ne"),
    # Alt+Up finds the last command that starts with what is typed, not simply the last one
    ("history 1", "p first", "first"),
    ("history 2", "p second", "second"),
    ("Alt+Up", f"p f{E}[1;3A", "first"),
]


def read_until(fd, pattern, timeout):
    out, end = "", time.time() + timeout
    while time.time() < end:
        if select.select([fd], [], [], 0.05)[0]:
            try:
                out += os.read(fd, 65536).decode("utf8", "replace")
            except OSError:
                break
            if re.search(pattern, out):
                return out
    return out


def main():
    shell = sys.argv[1]
    pid, fd = pty.fork()
    if pid == 0:
        os.environ["TERM"] = "xterm-256color"
        os.execvp(shell, [shell, "-i"])
    # the shell is ready once it runs a command (the quotes keep the echoed input from matching)
    # keep the test's commands out of a real history file: HISTFILE for the rest, the leading space for this line (zsh)
    os.write(fd, b" unset HISTFILE; echo rea''dy\r")
    if "ready" not in read_until(fd, "ready", 15):
        sys.exit(f"{shell}: did not start")
    bad = 0

    def run(name, keys, want):
        nonlocal bad
        time.sleep(0.2)
        os.write(fd, (keys + "\r").encode())
        out = read_until(fd, r"\[\[.*?\]\]", 3)
        got = re.search(r"\[\[(.*?)\]\]", out)
        got = got.group(1) if got else None
        if got != want:
            bad += 1
            print(f"{shell}: {name}: got {got!r}, want {want!r}")

    # prints [[arguments]]; the brackets are made in two parts so that typed text never matches
    os.write(fd, b"p() { printf '[%s%s]%s\\n' '[' \"$*\" ']'; }\r")
    for name, keys, want in CASES:
        run(name, keys, want[shell] if isinstance(want, dict) else want)
    os.write(fd, b"\x15exit\r")
    os.close(fd)
    os.waitpid(pid, 0)
    sys.exit(1 if bad else 0)


main()
