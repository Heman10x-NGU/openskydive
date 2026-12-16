"""Session logs in plain words: each request, its steps with times, and where it failed."""
from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

APP_LOG = "app.log.jsonl"  # what the Mac app itself noticed, next to the session logs
MAX_LINE = 220
Event = dict[str, Any]


def read_lines(path: Path) -> list[Event]:
    """The app's own log. Lines cut short by a crash are skipped."""
    out = []
    if not path.exists():
        return out
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if isinstance(rec, dict) and isinstance(rec.get("at"), (int, float)):
            out.append(rec)
    return out


def _seconds(ms) -> str:
    return f"{ms / 1000:.2f} s"


def _answer(a: Event) -> str:
    for key in ("choice", "probability", "score"):
        if a.get(key) is not None:
            value = a[key]
            return f"{a.get('name')}={value:.2f}" if isinstance(value, float) else f"{a.get('name')}={value}"
    return str(a.get("name"))


def _turn_done(e: Event) -> str:
    lines = "; ".join(x.strip() for x in (e.get("text") or "").splitlines() if x.strip())
    first = f", first word after {_seconds(e['ttft_ms'])}" if e.get("ttft_ms") is not None else ""
    return f"planner turn {e.get('turn')} answered{first}, {e.get('commands')} commands: {lines}"


# Event type -> words. A type that is not here is not shown: the file has it.
WORDS = {
    "decision": lambda e: f"decision model, {e.get('ms', 0):.0f} ms: {', '.join(_answer(a) for a in e.get('answers') or [])}",
    "decision_error": lambda e: f"decision model gave no answer after {e.get('ms') or 0:.0f} ms ({', '.join(e.get('questions') or [])}): {e.get('error')}",
    "decision_model": lambda e: "decision model is ready" if e.get("awake") else f"decision model is not answering: {e.get('error')}",
    "route": lambda e: f"understood as {e.get('mode')} ({e.get('reason')})" if e.get("addressed") else f"ignored: not meant for the app ({e.get('reason')})",
    "judged_meanwhile": lambda e: f"heard {e.get('text')!r} meanwhile: {'a new request' if e.get('addressed') else 'ignored'}",
    "path": lambda e: f"path: {e.get('path')}" + (f" -> {'; '.join(e['commands'])}" if e.get("commands") else "")
    + (f" (chosen by {e['chosen_by']})" if e.get("chosen_by") else ""),
    "controls_read": lambda e: f"read the app's controls in {e.get('ms', 0):.0f} ms: "
    + (f"{e['count']} found" if e.get("count") is not None else "no answer"),
    "task_start": lambda e: f"planner task started ({e.get('provider')}, {e.get('mode')})",
    "turn": lambda e: f"planner turn {e.get('turn')} asked, screenshot {_seconds(1000 * max(0, (e.get('request_t') or 0) - (e.get('frame_t') or 0)))} old",
    "turn_done": _turn_done,
    "rejected": lambda e: f"planner line not understood: {e.get('raw')!r} ({e.get('reason')})",
    "provider_error": lambda e: f"planner error: {e.get('error')}",
    "interrupt": lambda e: f"planner interrupted: {e.get('reason')}",
    "verdict": lambda e: f"safety check: {e.get('outcome')}" + (f", {e['reason']}" if e.get("reason") else "")
    + (f" (risk {e['risk']:.2f})" if e.get("risk") is not None else ""),
    "confirm": lambda e: f"asked you to approve: {e.get('summary')}",
    "confirm_reply": lambda e: "you approved" if e.get("approved") else "nobody answered the question" if e.get("timed_out") else "you refused",
    "send": lambda e: f"sent to the Mac ({e.get('mode')}): {e.get('line')}",
    "result": lambda e: "result: done" if e.get("ok") else f"result: {e.get('error') or 'failed'}",
    "say": lambda e: f"said: {e.get('text')}",
    "label": lambda e: f"status: {e.get('label')}",
    "frontmost": lambda e: f"app in front: {e.get('app')}",
    "shown_error": lambda e: f"error shown to you: {e.get('message')} [{e.get('code')}]",
    "fault": lambda e: f"crash in {e.get('where')}: {e.get('error')} at {' > '.join(e.get('at_code') or [])}",
    "run_done": lambda e: f"planner finished: {e.get('status')}, {e.get('summary') or e.get('error') or ''}",
    "user_stop": lambda e: f"you took over or stopped it ({e.get('scope')})",
    "barge_in": lambda e: "you started to speak",
    "task_stopped": lambda e: "task stopped",
    "replaced": lambda e: "replaced by newer words",
    "app": lambda e: f"app: {e.get('text')}",
}


def failed(e: Event) -> bool:
    kind = e["type"]
    return (
        kind in {"fault", "provider_error", "shown_error", "decision_error"}
        or (kind == "result" and not e.get("ok"))
        or (kind == "verdict" and e.get("outcome") == "block")
        or (kind == "confirm_reply" and not e.get("approved"))
        or (kind == "run_done" and e.get("status") not in ("done", "asked"))
    )


def _first_failure(events: list[Event]) -> Event | None:
    """What ended the request. A silent decision model has the word rules behind it."""
    return next((e for e in events if failed(e) and e["type"] != "decision_error"), None)


def _ending(events: list[Event]) -> str:
    if bad := _first_failure(events):
        at = f"+{bad['t'] - events[0]['t']:.2f} s"
        recovered = any(e["type"] == "run_done" and e.get("status") == "done" for e in events)
        return f"ok, after a failed step at {at}" if recovered else f"FAILED at {at}"
    kinds = {e["type"] for e in events}
    if any(e["type"] == "route" and not e.get("addressed") for e in events):
        return "ignored"
    if kinds & {"replaced", "user_stop", "task_stopped"}:
        return "stopped"
    return "ok" if kinds & {"result", "run_done", "say", "live"} or any(e.get("path") == "stop" for e in events) else "NO RESULT"


def _voice(e: Event) -> str:
    h = e.get("heard")
    if not isinstance(h, dict) or h.get("wait_ms") is None:
        return ""
    quiet = f"{_seconds(h['pause_ms'])} of silence to be sure you finished, then " if h.get("pause_ms") is not None else ""
    return (f"   voice: {_seconds(h.get('speech_ms') or 0)} of sound, {quiet}{_seconds(h['wait_ms'])} until the words were sent "
            f"(speech model {_seconds(h.get('stt_ms') or 0)})")


def _request(n: int, events: list[Event], started: float | None) -> str:
    head, start = events[0], events[0]["t"]
    when = time.strftime("%H:%M:%S ", time.localtime(started + start)) if started is not None else ""
    where = f" in {head['app']}" if head.get("app") else ""
    lines = [f"{n}. {when}{json.dumps(head.get('text') or '', ensure_ascii=False)}{where}: {_ending(events)}"]
    lines += [v] if (v := _voice(head)) else []
    previous = start
    for e in events[1:]:
        words = WORDS.get(e["type"])
        if words is None:
            continue
        text = " ".join(words(e).split())
        gap = e["t"] - previous
        previous = e["t"]
        lines.append(f" {'!' if failed(e) else ' '} +{e['t'] - start:.2f} s  {text[:MAX_LINE]}" + (f"  [waited {gap:.1f} s]" if gap >= 1 else ""))
    return "\n".join(lines)


def format_report(events: list[Event], app: list[Event] = ()) -> str:
    """One block per request, oldest first, after a block about the session."""
    first = events[0] if events else {}
    started = first.get("at") if first.get("type") == "session" else None
    merged = list(events)
    if started is not None and events:
        end = events[-1]["t"] + 60
        merged += [dict(t=a["at"] - started, type="app", text=a.get("text")) for a in app if -5 <= a["at"] - started <= end]
        merged.sort(key=lambda e: e["t"])
    groups: list[list[Event]] = [[]]
    for e in merged:
        if e["type"] == "heard":
            groups.append([])
        groups[-1].append(e)
    intro = [f"session: planner {first.get('provider')}, decision model {first.get('decider')}"]
    intro += [f"   {' '.join(WORDS[e['type']](e).split())[:MAX_LINE]}" for e in groups[0] if e["type"] in ("app", "fault", "decision_model", "shown_error")]
    blocks = [_request(n, g, started) for n, g in enumerate(groups[1:], 1)]
    return "\n\n".join(["\n".join(intro), *(blocks or ["no requests yet"])])
