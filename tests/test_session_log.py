"""The session log says what happened to every request, and the report shows where it failed."""
import asyncio
import json
import stat

import pytest

from skydrift import cli
from skydrift.config import Config
from skydrift.report import format_report
from skydrift.server import session as session_module
from skydrift.telemetry import Telemetry, read_run
from skydrift.clock import SessionClock
from test_review_fixes import next_event, push_frame, reply
from test_task_interrupts import Judge
from test_tier0_and_safety import run, ws_client, ws_send, ws_until


@pytest.fixture
def cfg(tmp_path):
    return Config(provider="fake", decider="local", log_sessions=True, runs_dir=str(tmp_path / "sessions"))


def events(s):
    return read_run(s.telemetry.path)


def kinds(evs):
    return [e["type"] for e in evs]


# ------------------------------------------------------------------ what is logged
def test_a_direct_command_is_logged_from_the_words_to_the_result(cfg):
    async def go():
        async with ws_client(cfg) as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.final", text="scroll down", app_name="Dia", focused_role="AXWebArea",
                          heard={"speech_ms": 900, "wait_ms": 120, "stt_ms": 60})
            _, data = await next_event(ws, "computer.commands")
            await reply(ws, data["cmds"][0])
            await ws_until(ws, "computer.label.updated", label="Listening")
            return events(s)
    evs = run(go())
    by = {e["type"]: e for e in evs}
    assert evs[0]["type"] == "session" and evs[0]["provider"] == "fake" and evs[0]["at"] > 1e9
    assert (by["heard"]["text"], by["heard"]["app"], by["heard"]["heard"]["stt_ms"]) == ("scroll down", "Dia", 60)
    assert (by["route"]["mode"], by["route"]["reason"]) == ("shortcut", "tier0_shortcut")
    assert by["path"]["path"] == "local rule"
    assert by["send"]["line"].startswith("scroll") and by["verdict"]["outcome"] == "allow"
    assert by["result"]["ok"] is True
    order = kinds(evs)
    assert order.index("heard") < order.index("route") < order.index("path") < order.index("send") < order.index("result")


def test_speech_for_someone_else_and_every_model_answer_are_logged(cfg, monkeypatch):
    monkeypatch.setattr(session_module, "get_decider", lambda *a, **k: Judge(0.1))

    async def go():
        async with ws_client(cfg) as (ws, s):
            await ws_send(ws, "input.text.final", text="yeah I saw that movie yesterday", app_name="Dia")
            while "route" not in kinds(events(s)):
                await asyncio.sleep(0.01)
            return events(s)
    by = {e["type"]: e for e in run(go())}
    assert by["route"]["addressed"] is False
    asked = by["decision"]
    assert asked["questions"] == ["addressed_to_agent"] and asked["backend"] == "judge"
    assert asked["answers"][0]["probability"] == 0.1 and asked["ms"] >= 0


def test_a_decision_model_that_does_not_answer_is_logged(cfg, monkeypatch):
    monkeypatch.setattr(session_module, "get_decider", lambda *a, **k: Judge(None))

    async def go():
        async with ws_client(cfg) as (ws, s):
            await ws_send(ws, "input.text.final", text="yeah I saw that movie yesterday", app_name="Dia")
            while "route" not in kinds(events(s)):
                await asyncio.sleep(0.01)
            return events(s)
    bad = [e for e in run(go()) if e["type"] == "decision_error"]
    assert bad and "ConnectionError" in bad[0]["error"]


def test_a_failed_command_and_a_crashed_task_name_the_reason(cfg, monkeypatch):
    def broken(*a, **k):
        raise RuntimeError("model gone")

    async def go():
        async with ws_client(cfg) as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.final", text="scroll down", app_name="Dia")
            _, data = await next_event(ws, "computer.commands")
            await reply(ws, data["cmds"][0], error="no_window")
            await ws_until(ws, "error")
            monkeypatch.setattr(session_module, "get_provider", broken)
            await ws_send(ws, "input.text.final", text="summarize this page", app_name="Dia")
            await ws_until(ws, "error", code="bad_event")
            return events(s)
    evs = run(go())
    assert [e["error"] for e in evs if e["type"] == "result"] == ["no_window"]
    assert any(e["type"] == "fault" and "model gone" in e["error"] for e in evs)


def test_words_said_into_a_password_field_never_reach_the_log(cfg):
    async def go():
        async with ws_client(cfg) as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.final", text="scroll down hunter2", app_name="Dia", focused_role="AXSecureTextField")
            await asyncio.sleep(0.2)
            await ws_send(ws, "input.text.final", text="scroll up", app_name="Dia", focused_role="AXWebArea")
            await next_event(ws, "computer.commands")
            return s.telemetry.path.read_text()
    text = run(go())
    assert "hunter2" not in text and "password field" in text and "scroll up" in text


def test_nothing_is_written_when_logging_is_off(tmp_path):
    async def go():
        async with ws_client(Config(provider="fake", decider="local", runs_dir=str(tmp_path / "x"))) as (ws, s):
            await ws_send(ws, "input.text.final", text="scroll down", app_name="Dia")
            await next_event(ws, "computer.commands")
            assert s.telemetry is None
    run(go())
    assert not (tmp_path / "x").exists()


def test_an_answer_that_never_comes_is_logged(cfg, monkeypatch):
    async def silent(self, key, kind, timeout, **data):
        await self.emit(kind, **data)

    async def go():
        async with ws_client(cfg, mode="background") as (ws, s):
            await push_frame(ws, s)
            monkeypatch.setattr(session_module.Session, "request", silent)
            await ws_send(ws, "input.text.final", text="scroll down", app_name="Dia")
            await ws_until(ws, "error", code="command_failed")
            await ws_send(ws, "input.text.final", text="close tab", app_name="Terminal")
            await ws_until(ws, "confirm.request")
            await ws_until(ws, "computer.label.updated", label="Listening")
            return events(s)
    evs = run(go())
    assert [e["error"] for e in evs if e["type"] == "result"] == ["no acknowledgement"]
    assert [(e["approved"], e["timed_out"]) for e in evs if e["type"] == "confirm_reply"] == [(False, True)]


# ------------------------------------------------------------------ the files
def test_logs_are_private_and_old_ones_are_removed(tmp_path):
    d = tmp_path / "sessions"
    for i in range(5):
        t = Telemetry(d, SessionClock(), session_id=f"s_{i}", keep=3)
        t.event("x")
        t.close()
    assert len(list(d.glob("*.jsonl"))) == 3 and (d / "s_4.jsonl").exists()
    assert stat.S_IMODE(d.stat().st_mode) == 0o700
    assert stat.S_IMODE((d / "s_4.jsonl").stat().st_mode) == 0o600


def test_a_full_disk_never_stops_a_request(tmp_path):
    t = Telemetry(tmp_path, SessionClock())

    class Full:
        def write(self, _):
            raise OSError("No space left on device")

        def close(self):
            pass

    t._fh.close()
    t._fh = Full()
    t.event("x")
    t.event("y")


# ------------------------------------------------------------------ the report
def write(path, *evs):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(e) + "\n" for e in evs))


def test_the_report_shows_each_step_and_marks_the_failure():
    text = format_report([
        dict(t=0.0, type="session", at=1_800_000_000.0, provider="codex:x", decider="systemone:y"),
        dict(t=5.0, type="heard", text="open youtube.com", app="Dia", heard=dict(speech_ms=1500, wait_ms=180, stt_ms=90)),
        dict(t=5.01, type="route", addressed=True, mode="shortcut", reason="tier0_shortcut", ms=1),
        dict(t=5.02, type="path", path="local rule", commands=["open_url youtube"]),
        dict(t=5.03, type="send", line="open_url youtube", mode="drive"),
        dict(t=5.40, type="result", ok=True, error=None),
        dict(t=9.0, type="heard", text="click Save", app="Notes"),
        dict(t=9.1, type="send", line="click 1 2", mode="drive"),
        dict(t=9.6, type="result", ok=False, error="no_window"),
    ])
    first, second = text.split("\n\n")[1:3]
    assert '"open youtube.com"' in first and "FAILED" not in first and "0.18" in first and "+0.40" in first
    assert '"click Save"' in second and "FAILED at +0.60 s" in second and "no_window" in second


@pytest.mark.parametrize("event, word", [
    (dict(type="route", addressed=False, reason="bystander"), "ignored"),
    (dict(type="replaced"), "stopped"),
    (dict(type="route", addressed=True, mode="vision_cua", reason="x"), "NO RESULT"),
    (dict(type="confirm_reply", approved=False, timed_out=True), "FAILED at +1.00 s"),
])
def test_the_headline_says_how_a_request_ended(event, word):
    text = format_report([dict(t=0.0, type="session", at=1000.0), dict(t=1.0, type="heard", text="hm"), dict(t=2.0, **event)])
    assert word in text.split("\n\n")[1].splitlines()[0]


@pytest.mark.parametrize("status, headline", [("done", "ok, after a failed step at +1.00 s"), ("stopped", "FAILED at +1.00 s")])
def test_the_headline_of_a_task_that_recovered(status, headline):
    text = format_report([
        dict(t=0.0, type="session", at=1000.0), dict(t=1.0, type="heard", text="hm"),
        dict(t=2.0, type="result", ok=False, error="no_window"), dict(t=3.0, type="run_done", status=status),
    ])
    assert text.split("\n\n")[1].splitlines()[0].endswith(headline)


def test_the_report_merges_what_the_app_itself_noticed():
    text = format_report(
        [dict(t=0.0, type="session", at=1000.0), dict(t=5.0, type="heard", text="scroll down"), dict(t=6.0, type="result", ok=True)],
        app=[dict(at=1005.5, text="capture failed: no permission"), dict(at=90.0, text="another day")])
    assert text.index("scroll down") < text.index("capture failed") < text.index("result") and "another day" not in text


def test_the_log_command_prints_the_newest_session(tmp_path, capsys):
    write(tmp_path / "s_a.jsonl", dict(t=0, type="session", at=1000.0), dict(t=1, type="heard", text="scroll down"))
    (tmp_path / "app.log.jsonl").write_text(json.dumps(dict(at=1001.2, text="from the app")) + "\n")
    assert cli.main(["log", str(tmp_path)]) == 0
    out = capsys.readouterr().out
    assert "scroll down" in out and "from the app" in out
    assert cli.main(["log", str(tmp_path / "none")]) == 1
