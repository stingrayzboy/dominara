#!/usr/bin/env python3
"""Run a command on a real pseudo-terminal and answer its prompts from a script (a tiny 'expect'), standard library only.
   pty_run.py [--timeout N] [--size COLSxROWS] --expect 'REGEX=>TEXT' [--keys 'REGEX=>KEYS' | --silent-keys 'REGEX=>KEYS' ...] -- COMMAND [ARGS...]
Each --expect waits until the output so far (since the previous match) matches REGEX, then types TEXT and Enter.
TEXT may be empty (just Enter). --keys is the same but sends KEYS exactly, with no Enter added. --silent-keys waits until the child disables terminal echo first. Escapes turn into characters
(\x1b[B is the Down arrow, \x03 is Ctrl-C, \x20 is Space, \n is Enter). --size sets the window size the program sees. Everything the command prints is copied to stdout. Exit code = the command's; 124 on a timeout,
125 if a prompt never showed up."""
import os, pty, re, select, sys, termios, time

def main():
    args = sys.argv[1:]
    timeout, expects, size = 20.0, [], None
    while args and args[0] != "--":
        if args[0] == "--timeout": timeout = float(args[1]); args = args[2:]
        elif args[0] == "--expect":
            rx, _, txt = args[1].partition("=>"); expects.append((re.compile(rx, re.S), txt, True, False)); args = args[2:]
        elif args[0] == "--keys":
            rx, _, txt = args[1].partition("=>"); expects.append((re.compile(rx, re.S), txt.encode().decode("unicode_escape"), False, False)); args = args[2:]
        elif args[0] == "--silent-keys":
            rx, _, txt = args[1].partition("=>"); expects.append((re.compile(rx, re.S), txt.encode().decode("unicode_escape"), False, True)); args = args[2:]
        elif args[0] == "--size": size = args[1]; args = args[2:]
        else: sys.exit("bad option " + args[0])
    cmd = args[1:]
    pid, fd = pty.fork()
    if pid == 0:
        os.execvp(cmd[0], cmd)
    if size:
        import fcntl, struct, termios
        c, _, r = size.partition("x"); fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", int(r or 24), int(c), 0, 0))
    buf, pending, deadline, missed = b"", list(expects), time.time() + timeout, False
    status = 0
    while True:
        if time.time() > deadline:
            os.kill(pid, 9); os.waitpid(pid, 0); sys.stdout.write("\n[pty_run: timeout]\n"); sys.exit(124)
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: data = os.read(fd, 4096)
            except OSError: data = b""
            if not data: break
            sys.stdout.write(data.decode("utf-8", "replace")); sys.stdout.flush()
            buf += data
            while pending and pending[0][0].search(buf.decode("utf-8", "replace")):
                rx, txt, enter, silent = pending.pop(0); buf = b""
                if silent:
                    end = time.monotonic() + min(timeout, 5.0)
                    while termios.tcgetattr(fd)[3] & termios.ECHO and time.monotonic() < end:
                        select.select([], [], [], 0.01)
                    if termios.tcgetattr(fd)[3] & termios.ECHO:
                        sys.stdout.write("\n[pty_run: terminal did not disable echo before raw input]\n"); sys.exit(125)
                else:
                    time.sleep(0.05)
                os.write(fd, (txt + ("\n" if enter else "")).encode())
    _, st = os.waitpid(pid, 0)
    status = os.waitstatus_to_exitcode(st)
    if pending and status == 0:
        sys.stdout.write("\n[pty_run: a prompt never appeared: %s]\n" % pending[0][0].pattern); sys.exit(125)
    sys.exit(status)

main()
