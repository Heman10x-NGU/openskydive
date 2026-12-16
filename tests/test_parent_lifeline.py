"""A brain started by the app exits when the app dies. The app holds the write
end of the brain's stdin; end of file there means the app is gone."""
from __future__ import annotations

import os
import signal
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory

import pytest

LIFELINE = "OPENSKYDIVE_EXIT_WITH_PARENT"
SERVE = [sys.executable, "-m", "freefall.cli", "serve", "--port", "0", "--provider", "fake:demo"]


@pytest.fixture
def home():
    # A Unix socket path over 104 characters fails, so not under $TMPDIR.
    with TemporaryDirectory(dir="/tmp", prefix="osd-") as directory:
        yield directory


def brain_env(home, lifeline):
    env = {**os.environ, "HOME": home, "FREEFALL_DECIDER": "local", "PYTHONUNBUFFERED": "1"}
    env.pop(LIFELINE, None)
    return {**env, LIFELINE: "1"} if lifeline else env


def until_ready(stdout):
    lines = []
    for line in stdout:
        lines.append(line)
        if "OPENSKYDIVE_READY" in line:
            return lines
    raise AssertionError(f"brain never got ready: {lines}")


@contextmanager
def brain(home, *, lifeline=True, stdin=subprocess.PIPE):
    child = subprocess.Popen(SERVE, env=brain_env(home, lifeline), cwd=home, text=True,
                             stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        yield child, until_ready(child.stdout)
    finally:
        child.kill()
        child.wait()
        child.stdout.close()
        if child.stdin:
            child.stdin.close()


def sockets(home):
    return sorted(p.name for p in Path(home, ".openskydive").glob("*.sock"))


def test_end_of_file_on_stdin_stops_the_brain_and_removes_its_sockets(home):
    with brain(home) as (child, _):
        assert len(sockets(home)) == 2
        child.stdin.write("ignored")  # only end of file counts
        child.stdin.flush()
        time.sleep(0.3)
        assert child.poll() is None
        child.stdin.close()
        assert child.wait(2) == -signal.SIGTERM
        assert sockets(home) == []


def test_killing_the_parent_stops_the_brain(home):
    # The parent stands in for the app: it holds the pipe and gets no chance to clean up.
    code = ("import subprocess, sys, time\n"
            "child = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE)\n"
            "print('BRAIN', child.pid, flush=True)\n"
            "time.sleep(60)\n")
    parent = subprocess.Popen([sys.executable, "-c", code, *SERVE], env=brain_env(home, True), cwd=home,
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    pid = None
    try:
        pid = next(int(line.split()[1]) for line in until_ready(parent.stdout) if line.startswith("BRAIN"))
        parent.kill()
        parent.wait()
        deadline = time.monotonic() + 2
        while alive(pid) and time.monotonic() < deadline:
            time.sleep(0.02)
        assert not alive(pid)
        assert sockets(home) == []
    finally:
        parent.kill()
        if pid and alive(pid):
            os.kill(pid, signal.SIGKILL)
        parent.communicate()


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def test_an_active_link_to_another_brain_survives(home):
    with brain(home) as (first, _), brain(home):  # the second brain takes over the link
        active = Path(home, ".openskydive", "control-active.sock")
        target = os.readlink(active)
        first.stdin.close()
        first.wait(2)
        assert os.readlink(active) == target
        assert sockets(home) == sorted(["control-active.sock", target])


@pytest.mark.parametrize("closed_pipe", [False, True], ids=["dev-null", "closed-pipe"])
def test_a_brain_started_by_hand_ignores_stdin(home, closed_pipe):
    with brain(home, lifeline=False, stdin=subprocess.PIPE if closed_pipe else subprocess.DEVNULL) as (child, _):
        if closed_pipe:
            child.stdin.close()
        time.sleep(1)
        assert child.poll() is None
        assert len(sockets(home)) == 2


def test_stdin_that_cannot_be_watched_is_one_note_and_the_brain_serves(home):
    with brain(home, stdin=subprocess.DEVNULL) as (child, lines):
        time.sleep(1)
        assert child.poll() is None
        assert len(sockets(home)) == 2
        if sys.platform == "darwin":  # kqueue refuses /dev/null
            assert len([line for line in lines if "stdin" in line]) == 1
