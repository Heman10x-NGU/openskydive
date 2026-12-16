"""Installing the local decision model, with the commands recorded instead of run."""
import re
from pathlib import Path

import pytest

from skydrift import decider_install as d

ROOT = Path(__file__).resolve().parent.parent


def recorder(venv: Path, fail_at: str = ""):
    calls: list[list[str]] = []

    def run(command):
        calls.append(list(command))
        if fail_at and fail_at in command:
            raise SystemExit(1)
        if "venv" in command:
            (venv / "bin").mkdir(parents=True, exist_ok=True)
            (venv / "bin" / "python").touch(mode=0o755)

    return calls, run


def test_it_makes_the_venv_then_fetches_the_pinned_model(tmp_path):
    venv = tmp_path / "home" / "venv"
    calls, run = recorder(venv)
    d.install(run, venv, python="/py")
    assert [c[0] for c in calls] == ["/py", f"{venv}/bin/python", f"{venv}/bin/python"]
    assert calls[1][-1] == f"opendecider[serve]=={d.VERSION}"
    assert calls[2][-2:] == [d.MODEL, d.REVISION]
    assert d.marker(venv).exists()


def test_a_second_run_only_checks_the_model(tmp_path):
    calls, run = recorder(tmp_path)
    d.install(run, tmp_path, python="/py")
    calls.clear()
    d.install(run, tmp_path, python="/py")
    assert len(calls) == 1


def test_an_interrupted_install_starts_over(tmp_path):
    _, broken = recorder(tmp_path, fail_at="pip")
    with pytest.raises(SystemExit):
        d.install(broken, tmp_path, python="/py")
    assert not d.marker(tmp_path).exists()
    calls, run = recorder(tmp_path)
    d.install(run, tmp_path, python="/py")
    assert len(calls) == 3


def test_a_venv_whose_python_went_away_is_made_again(tmp_path):
    calls, run = recorder(tmp_path)
    d.install(run, tmp_path, python="/py")
    (tmp_path / "bin" / "python").unlink()
    calls.clear()
    d.install(run, tmp_path, python="/py")
    assert len(calls) == 3


def test_uv_steps_in_and_without_either_it_says_so(tmp_path):
    calls, run = recorder(tmp_path)
    d.install(run, tmp_path, uv="/uv")
    assert calls[0][:2] == ["/uv", "venv"]
    with pytest.raises(SystemExit, match="Python 3.10 to 3.14"):
        d.install(run, tmp_path / "other")


def test_python_versions():
    assert d.supported((3, 10)) and d.supported((3, 14, 4))
    assert not d.supported((3, 15)) and not d.supported((3, 9))


def test_the_app_starts_the_model_this_installs():
    swift = (ROOT / "app/Sources/SkydriftClient/DeciderProcess.swift").read_text()
    assert re.search(r'model = "(.+)"', swift).group(1) == d.MODEL
    assert re.search(r'revision = "(.+)"', swift).group(1) == d.REVISION
