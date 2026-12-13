"""Terminal workload and deterministic rendering fixtures for AppKit tests."""

import base64
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import termios
import time
import tty

ESC = "\x1b"
INPUT = sys.stdin.fileno()


def output(text):
    sys.stdout.write(text)
    sys.stdout.flush()


def marker(name, value):
    path = Path(name)
    path.with_suffix(".tmp").write_text(value + "\n")
    path.with_suffix(".tmp").replace(path)


def key(timeout):
    if select.select([INPUT], [], [], timeout)[0]:
        return os.read(INPUT, 1)
    return b""


def primary_then_editor(nvim):
    initial = termios.tcgetattr(INPUT)
    tty.setcbreak(INPUT)
    try:
        output(f"{ESC}[2J{ESC}[Hsmoosh primary screen{ESC}[2;1H")
        if key(12) != b"e":
            raise RuntimeError("Expected the editor launch key")
    finally:
        termios.tcsetattr(INPUT, termios.TCSADRAIN, initial)

    Path("editor.vim").write_text("""\
set mouse=a
set noshowmode noruler laststatus=0
call setline(1, ["smoosh alternate editor", "abcdefghijklmnop"])
call cursor(1, 1)
nnoremap <silent> s :call writefile([string(line('.')), string(col('.'))] + getline(1, '$'), 'editor.tmp')<bar>call rename('editor.tmp', 'editor-state')<CR>
nnoremap <silent> q :qa!<CR>
""")
    subprocess.run(
        [nvim, "-u", "NONE", "-i", "NONE", "-n", "-S", "editor.vim"],
        check=True, timeout=35,
    )
    marker("editor-exit", "0")


def stream():
    initial = termios.tcgetattr(INPUT)
    tty.setcbreak(INPUT)
    signals = 0

    def resized(_number, _frame):
        nonlocal signals
        signals += 1

    previous = signal.signal(signal.SIGWINCH, resized)
    try:
        marker("stream-ready", "ready")
        if key(12) != b"g":
            raise RuntimeError("Expected the stream launch key")
        output(f"{ESC}[?1049h{ESC}[?25l")
        deadline = time.monotonic() + 20
        last = "-"
        count = 0
        while time.monotonic() < deadline:
            columns, rows = os.get_terminal_size(INPUT)
            marker("grid", f"{columns} {rows} {signals}")
            output(
                f"{ESC}[3;{rows}r{ESC}[3;1H"
                + (f"stream batch {count:05d}\r\n" * 250)
                + f"{ESC}[Hredraw {last} {columns}x{rows}{ESC}[K"
            )
            count += 250
            received = key(0.025)
            if received == b"q":
                marker("stream-done", str(count))
                return
            if received and received in b"asdf":
                last = received.decode()
                marker(f"key-{last}", f"{columns} {rows} {signals}")
        raise RuntimeError("The updated terminal never sent the stream exit key")
    finally:
        output(f"{ESC}[r{ESC}[?25h{ESC}[?1049l")
        signal.signal(signal.SIGWINCH, previous)
        termios.tcsetattr(INPUT, termios.TCSADRAIN, initial)


def render():
    initial = termios.tcgetattr(INPUT)
    tty.setcbreak(INPUT)
    try:
        # Two SGR 48;2 backgrounds followed by a 4x2 RGB Kitty image,
        # scaled to 8 columns by 3 rows. The image is cyan on the left.
        colors = (
            f"{ESC}[48;2;37;115;169m" + " " * 4
            + f"{ESC}[48;2;217;97;43m" + " " * 4 + f"{ESC}[0m"
        )
        row = bytes([0, 241, 161] * 2 + [223, 42, 167] * 2)
        image = base64.b64encode(row * 2).decode()
        graphics = f"{ESC}_Ga=T,f=24,s=4,v=2,c=8,r=3,q=2;{image}{ESC}\\"
        output(
            f"{ESC}[2J{ESC}[?25l{ESC}[H{colors}{ESC}[4;1H"
            f"{graphics}{ESC}[8;1Hsmoosh render reference"
        )
        key(12)
    finally:
        output(f"{ESC}[?25h")
        termios.tcsetattr(INPUT, termios.TCSADRAIN, initial)


mode, directory, *arguments = sys.argv[1:]
home = str(Path(directory).parent / "home")
os.environ.update(HOME=home, XDG_CONFIG_HOME=home, XDG_DATA_HOME=home, XDG_STATE_HOME=home, XDG_CACHE_HOME=home)
os.chdir(directory)
if mode in ("workflow", "remote-workflow"):
    if mode == "remote-workflow":
        connection = os.environ.get("SSH_CONNECTION", "").split()
        if len(connection) != 4 or connection[0] != "127.0.0.1" or connection[2] != "127.0.0.1":
            raise RuntimeError("The SSH session did not originate on IPv4 loopback")
        if not os.environ.get("SSH_TTY", "").startswith("/dev/tty"):
            raise RuntimeError("The SSH session did not allocate a remote PTY")
        marker("remote-pty", "loopback")
    primary_then_editor(*arguments)
    stream()
    # Leave the restored PTY available until the test detaches and ends it.
    key(12)
elif mode == "render":
    render()
else:
    raise ValueError(f"Unknown terminal fixture mode {mode}")
