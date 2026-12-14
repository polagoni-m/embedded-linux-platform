# SPDX-License-Identifier: MIT
"""Helpers for driving QEMU guests over the serial console (pexpect) and QMP."""
from __future__ import annotations

import json
import os
import re
import socket
import time
from pathlib import Path

import pexpect

REPO = Path(__file__).resolve().parents[2]
RESULTS = REPO / "results"
PROMPT = "# "


class Qmp:
    """Tiny synchronous QMP client (unix socket)."""

    def __init__(self, path: str, timeout: float = 10.0):
        deadline = time.monotonic() + timeout
        while True:
            try:
                self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.sock.connect(path)
                break
            except (FileNotFoundError, ConnectionRefusedError):
                self.sock.close()
                if time.monotonic() > deadline:
                    raise
                time.sleep(0.1)
        self.f = self.sock.makefile("rwb", buffering=0)
        json.loads(self.f.readline())  # greeting
        self.cmd("qmp_capabilities")

    def cmd(self, name: str, **args):
        msg = {"execute": name}
        if args:
            msg["arguments"] = args
        self.f.write((json.dumps(msg) + "\n").encode())
        while True:
            reply = json.loads(self.f.readline())
            if "event" in reply:
                continue
            if "error" in reply:
                raise RuntimeError(f"QMP {name}: {reply['error']}")
            return reply.get("return")

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


class Console:
    """pexpect wrapper around a QEMU serial console."""

    def __init__(self, cmd: str, log_path: Path, timeout: float = 120.0, env=None):
        log_path.parent.mkdir(parents=True, exist_ok=True)
        self.log = open(log_path, "w", encoding="utf-8", errors="replace")
        self.t0 = time.monotonic()
        self.child = pexpect.spawn(
            "/bin/bash", ["-c", cmd], encoding="utf-8", codec_errors="replace", timeout=timeout,
            env=env or os.environ.copy(), dimensions=(50, 400),
        )
        self.child.logfile_read = self.log

    def elapsed(self) -> float:
        return time.monotonic() - self.t0

    def expect(self, pattern, timeout=None):
        return self.child.expect(pattern, timeout=timeout)

    def login(self, user: str = "root", timeout: float = 120.0) -> float:
        """Wait for the getty prompt, log in, return host seconds to the prompt."""
        self.child.expect(r"login: ", timeout=timeout)
        t = self.elapsed()
        self.child.sendline(user)
        self.child.expect(PROMPT, timeout=30)
        self.run("dmesg -n 1")  # keep kernel messages off the console from here on
        return t

    def run(self, cmd: str, timeout: float = 60.0) -> tuple[int, str]:
        """Run a shell command on the guest, return (exit status, output)."""
        marker = f"__RC{int(time.monotonic() * 1000) % 100000}__"
        self.child.sendline(f"{cmd}; echo {marker}=$?")
        self.child.expect(re.escape(marker) + r"=(\d+)", timeout=timeout)
        rc = int(self.child.match.group(1))
        out = self.child.before
        self.child.expect(PROMPT, timeout=10)
        # drop the echoed command line (the guest tty may wrap it over several lines)
        out = out.replace("\r", "")
        echo = f"echo {marker}=$?"
        flat = out.replace("\n", "")
        if echo in flat:
            # find where the echoed command ends in the un-flattened text
            idx, seen = 0, 0
            target = flat.index(echo) + len(echo)
            while seen < target and idx < len(out):
                if out[idx] != "\n":
                    seen += 1
                idx += 1
            out = out[idx:]
        return rc, out.strip()

    def check(self, cmd: str, timeout: float = 60.0) -> str:
        rc, out = self.run(cmd, timeout)
        assert rc == 0, f"'{cmd}' failed rc={rc}:\n{out}"
        return out

    def close(self):
        try:
            if self.child.isalive():
                self.child.sendcontrol("a")
                self.child.send("x")
                self.child.expect(pexpect.EOF, timeout=10)
        except (pexpect.TIMEOUT, pexpect.EOF, OSError):
            pass
        finally:
            if self.child.isalive():
                self.child.terminate(force=True)
            self.log.close()


def udp_listener(port: int, host: str = "127.0.0.1") -> socket.socket:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, port))
    s.settimeout(0.5)
    return s
