"""Install the local decision model: `python -m skydrift.decider_install`.

The app's first run and `make decider-install` both call this. The model needs
torch and the brain does not, so it gets a venv of its own in ~/.skydrift.
Standard library only. Running it again continues where it stopped.
"""
from __future__ import annotations

import os
import shutil
import signal
import subprocess
import sys
from collections.abc import Callable, Sequence
from pathlib import Path

# The app starts the model, so keep these in step with DeciderProcess.swift.
MODEL = "manjunathshiva/opendecider-nano"
REVISION = "1e1f0a7322e446c5ae9bbe840df11680f18a752a"
VERSION = "0.9.0"
VENV = Path.home() / ".skydrift" / "decider-venv"
DOWNLOAD = "import sys; from huggingface_hub import snapshot_download; snapshot_download(sys.argv[1], revision=sys.argv[2])"

Run = Callable[[Sequence[str]], None]


def supported(version: Sequence[int]) -> bool:
    """torch has no build for Python 3.15 yet."""
    return (3, 10) <= tuple(version[:2]) < (3, 15)


def marker(venv: Path) -> Path:
    """Written last, so an interrupted install starts over. The app looks for it too."""
    return venv / f".opendecider-{VERSION}"


def python_command() -> str | None:
    """This Python when torch supports it, else another one on the PATH."""
    if supported(sys.version_info):
        return sys.executable
    names = ("python3.13", "python3.12", "python3.11", "python3.14", "python3.10")
    return next((path for path in map(shutil.which, names) if path), None)


def install(run: Run, venv: Path = VENV, python: str | None = None, uv: str | None = None) -> None:
    """Make the venv, then fetch the weights. `run` raises when a command fails."""
    own = str(venv / "bin" / "python")
    package = f"opendecider[serve]=={VERSION}"
    if not marker(venv).exists() or not os.access(own, os.X_OK):
        venv.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        if python:
            run([python, "-m", "venv", "--clear", str(venv)])
            run([own, "-m", "pip", "install", "--disable-pip-version-check", package])
        elif uv:
            run([uv, "venv", "--clear", "--python", ">=3.10,<3.15", str(venv)])
            run([uv, "pip", "install", "--python", own, package])
        else:
            raise SystemExit("error: the decision model needs Python 3.10 to 3.14, or uv (https://docs.astral.sh/uv/)")
        marker(venv).touch()
    run([own, "-c", DOWNLOAD, MODEL, REVISION])


def _run(command: Sequence[str]) -> None:
    """Run one step and take it down with us when the app stops the install."""
    child = subprocess.Popen(command)
    signal.signal(signal.SIGTERM, lambda *_: (child.terminate(), sys.exit(143)))
    code = child.wait()
    if code:
        raise SystemExit(code)


if __name__ == "__main__":
    install(_run, python=python_command(), uv=shutil.which("uv"))
