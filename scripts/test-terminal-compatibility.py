"""Run Smoosh's terminal compatibility regression on a logged-in Mac."""

import os
from pathlib import Path
import pwd
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading


ROOT = Path(__file__).resolve().parents[1]
ALIAS = "smoosh-test"


def configure(directory, port):
    for name in ("local", "remote", "home", "host"):
        (directory / name).mkdir(mode=0o700)
    for name in ("ssh-host", "ssh-client"):
        subprocess.run(
            ["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", ALIAS, "-f", directory / name],
            check=True, timeout=5,
        )

    public_key = (directory / "ssh-host.pub").read_text().split()[:2]
    (directory / "known_hosts").write_text(f"{ALIAS} {' '.join(public_key)}\n")
    client_key = (directory / "ssh-client.pub").read_text()
    (directory / "authorized_keys").write_text(f"restrict,pty {client_key}")
    worker = directory / "fixture.py"
    worker.write_bytes((ROOT / "scripts/compatibility/fixture.py").read_bytes())
    # The host command is limited to this fixture, even if a different SSH
    # command is requested. Its temporary home also isolates shell startup.
    nvim = shutil.which("nvim")
    if nvim is None:
        raise RuntimeError("Install Neovim and put nvim on PATH before running this test")
    force_command = shlex.join(["/usr/bin/python3", str(worker), "remote-workflow", str(directory / "remote"), str(Path(nvim).resolve())])
    home = directory / "home"
    # sshd's StrictModes rejects an authorized-keys path under /private/tmp.
    # This fixture instead relies on its mode 0700 root and ephemeral key.
    (directory / "server.conf").write_text(f"""\
HostKey {directory / "ssh-host"}
AuthorizedKeysFile {directory / "authorized_keys"}
StrictModes no
AuthenticationMethods publickey
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
PermitUserRC no
DisableForwarding yes
LoginGraceTime 15
SetEnv HOME={home} ZDOTDIR={home} XDG_CONFIG_HOME={home}
ForceCommand {force_command}
""")

    account = pwd.getpwuid(os.getuid()).pw_name
    (directory / "client.conf").write_text(f"""\
Host {ALIAS}
    HostName 127.0.0.1
    HostKeyAlias {ALIAS}
    Port {port}
    User {account}
    BatchMode yes
    IdentityAgent none
    IdentitiesOnly yes
    IdentityFile {directory / "ssh-client"}
    UserKnownHostsFile {directory / "known_hosts"}
    GlobalKnownHostsFile /dev/null
    StrictHostKeyChecking yes
    UpdateHostKeys no
    ClearAllForwardings yes
    EscapeChar none
    ConnectTimeout 5
""")


def serve_one(listener, directory, stop, errors):
    try:
        # Keep the ephemeral port reserved until the single expected client
        # connects. Hand the accepted socket directly to unprivileged sshd.
        listener.settimeout(0.2)
        while not stop.is_set():
            try:
                connection, _ = listener.accept()
                break
            except socket.timeout:
                continue
        else:
            return

        with connection, (directory / "server.log").open("wb") as log:
            server = subprocess.Popen(
                ["/usr/sbin/sshd", "-i", "-e", "-f", directory / "server.conf"],
                stdin=connection, stdout=connection, stderr=log, start_new_session=True,
            )
            try:
                while server.poll() is None and not stop.wait(0.2):
                    pass
            finally:
                # The sshd session can fork children. This group only
                # contains processes from the temporary loopback target.
                try:
                    os.killpg(server.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
                server.wait(timeout=5)
    except (OSError, subprocess.SubprocessError) as error:
        errors.append(error)


def main():
    tmux = shutil.which("tmux")
    if tmux is None:
        raise RuntimeError("Install tmux and put it on PATH before running this test")
    with tempfile.TemporaryDirectory(prefix="smoosh-compat-", dir="/private/tmp") as tmp:
        directory = Path(tmp)
        with socket.create_server(("127.0.0.1", 0), backlog=1) as listener:
            configure(directory, listener.getsockname()[1])
            stop = threading.Event()
            errors = []
            server = threading.Thread(target=serve_one, args=(listener, directory, stop, errors))
            server.start()
            try:
                with subprocess.Popen(
                    ["swift", "test", "-c", "release", "--arch", "arm64", "--filter",
                     "terminalCompatibility", *sys.argv[1:]],
                    cwd=ROOT, env={**os.environ, "SMOOSH_COMPATIBILITY_DIRECTORY": tmp},
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True,
                ) as tests:
                    try:
                        output, _ = tests.communicate(timeout=240)
                    except (KeyboardInterrupt, subprocess.TimeoutExpired):
                        try:
                            os.killpg(tests.pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                        output, _ = tests.communicate(timeout=5)
                        print(output, end="")
                        raise
                print(output, end="")
            finally:
                stop.set()
                server.join()
                host_socket = directory / "host/s"
                if host_socket.exists():
                    subprocess.run(
                        [tmux, "-S", host_socket, "-f", "/dev/null", "kill-server"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5,
                    )

        if errors:
            raise RuntimeError("The loopback SSH server failed") from errors[0]
        if tests.returncode or "Test terminalCompatibility() passed" not in output:
            log = directory / "server.log"
            if log.exists():
                print(log.read_text(), file=sys.stderr, end="")
            return tests.returncode or 1
        return 0


if __name__ == "__main__":
    sys.exit(main())
