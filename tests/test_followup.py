"""Tests for Ticket 09 Part C: agent question handling, recent cross-task
follow-up context, and answer routing."""
from __future__ import annotations

import asyncio
from collections import deque

import pytest

from freefall.act.executor import Executor
from freefall.act.quartz import DryRunBackend
from freefall.brain import Brain, BrainConfig
from freefall.brain.loop import is_question
from freefall.brain.prompt import SYSTEM_PROMPT
from freefall.capture.ring import FrameRing
from freefall.clock import SessionClock
from freefall.config import Config
from freefall.decide.fake import FakeDecider
from freefall.fastpath import FastPath
from freefall.providers.fake import FakeProvider
from freefall.router import route_utterance
from freefall.safety.gate import SafetyGate
from freefall.safety.killswitch import KillSwitch
from freefall.server.session import (
    EXCHANGE_BLOCK_MAX,
    EXCHANGE_HEADER,
    EXCHANGE_MAX,
    Exchange,
    Session,
    format_exchanges,
)
from freefall.types import DisplayGeometry, Frame
from test_review_fixes import next_command, next_event, push_frame, reply
from test_tier0_and_safety import run, ws_client, ws_send, ws_until

DISPLAY = DisplayGeometry(1, 0, 0, 1512, 982, 2.0)


class ManualClock(SessionClock):
    """Controllable monotonic session clock for expiry and window tests."""

    def __init__(self, start: float = 100.0):
        super().__init__()
        self._now = start

    def now(self) -> float:
        return self._now

    def advance(self, seconds: float) -> float:
        self._now += seconds
        return self._now


def make_brain(script, *, decider=None, delay=0.0, **cfg):
    clock = SessionClock()
    ring = FrameRing()
    ring.push(Frame(b"\xff\xd8jpeg", 1280, 831, clock.now(), display=DISPLAY))
    backend = DryRunBackend()
    ks = KillSwitch()
    provider = FakeProvider(script=script, chunk=5, delay_s=delay)
    decider = decider or FakeDecider({"risk": 0, "step_done": 0.9})
    brain = Brain(
        provider=provider,
        decider=decider,
        ring=ring,
        executor=Executor(backend, clock, ks),
        gate=SafetyGate(decider),
        clock=clock,
        killswitch=ks,
        config=BrainConfig(**{"max_turns": 3, **cfg}),
        printer=lambda msg: None,
    )
    return brain, provider, backend, decider


def script_planner(monkeypatch, scripts):
    """Install a scripted FakeProvider sequence across tasks; return captured user contexts."""
    contexts: list[str] = []
    idx = [0]

    class Scripted(FakeProvider):
        async def stream(self, messages, **kw):
            contexts.append(messages[1].content)
            text = scripts[min(idx[0], len(scripts) - 1)]
            idx[0] += 1
            yield text

    monkeypatch.setattr("freefall.server.session.get_provider", lambda *a, **kw: Scripted())
    return contexts


# ============================================================================
# C1: Asking a question ends the run
# ============================================================================

def test_is_question_ignores_trailing_spaces_and_quotes():
    assert is_question("Who?")
    assert is_question("What would you like me to text Divyanj?   ")
    assert is_question('He asked "Who?"')
    assert is_question("Who? ' ")
    assert is_question("Send it to Divyanj?” ")
    assert not is_question("Done.")
    assert not is_question("What? No.")
    assert not is_question("")
    assert not is_question("   ")


def test_prompt_documents_question_ends_turn():
    assert 'Asking the user with say "...?" ends your turn. Their answer arrives as the next task.' in SYSTEM_PROMPT


def test_say_question_stops_subsequent_commands_in_same_turn():
    brain, provider, backend, decider = make_brain(['say "Who?"\nopen_app "Dia"\nclick 10 10\n'])
    result = run(brain.run("text someone"))
    assert result.status == "asked"
    assert result.summary == "Who?"
    assert result.turns == 1
    assert [t.command for t in result.timings] == ['say "Who?"']
    assert backend.posted == []
    assert not any("step_done" in c["questions"] for c in decider.calls)


def test_say_statement_does_not_end_run():
    brain, provider, backend, _ = make_brain(['say "Done."\nclick 10 10\ndone "clicked"\n'])
    result = run(brain.run("click once"))
    assert result.status == "done"
    assert result.summary == "clicked"
    assert [t.command for t in result.timings] == ['say "Done."', "click 10 10", 'done "clicked"']
    assert any(e.kind == "mouse_down" for e in backend.posted)


def test_say_question_beats_done_and_skips_verify_done():
    for script in ('say "Who?"\ndone "x"\n', 'done "x"\nsay "Who?"\n'):
        decider = FakeDecider({"risk": 0, "step_done": 0.0})
        brain, _, _, _ = make_brain([script], decider=decider)
        result = run(brain.run("send message"))
        assert result.status == "asked"
        assert result.summary == "Who?"
        assert result.verified_p is None
        assert not any("step_done" in c["questions"] for c in decider.calls)


def test_say_question_with_trailing_quotes_ends_run():
    brain, _, backend, _ = make_brain(['say "Did you mean \\"Divyanj?\\" "\nclick 5 5\n'])
    result = run(brain.run("send message"))
    assert result.status == "asked"
    assert len(result.timings) == 1
    assert backend.posted == []


def test_killswitch_takes_precedence_over_asked():
    brain, _, _, _ = make_brain(['say "Who?"\n'])
    orig_execute = brain.executor.execute

    async def execute_and_kill(cmd, frame):
        res = await orig_execute(cmd, frame)
        brain.killswitch.trigger("user escape")
        return res

    brain.executor.execute = execute_and_kill
    result = run(brain.run("text someone"))
    assert result.status == "stopped"
    assert result.summary == "user escape"


def test_session_question_skips_open_app_and_emits_no_error(monkeypatch):
    script_planner(monkeypatch, ['say "Who?"\nopen_app "Dia"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.final", text="send a text to someone", app_name="WhatsApp")
            seen_events = []
            cmds_sent = []
            async with asyncio.timeout(3):
                while True:
                    kind, data = await next_event(
                        ws, "say", "computer.commands", "task.updated", "error", "computer.label.updated"
                    )
                    seen_events.append((kind, data))
                    if kind == "computer.commands":
                        cmd = data["cmds"][0]
                        cmds_sent.append(cmd["line"])
                        await reply(ws, cmd)
                    elif kind == "computer.label.updated" and data["label"] == "Listening":
                        break
            assert cmds_sent == ['say "Who?"']
            assert any(k == "say" and d["text"] == "Who?" for k, d in seen_events)
            assert not any(k == "error" for k, _ in seen_events)
            assert s.stopped == set()
            assert any(k == "task.updated" and d["state"] == "done" for k, d in seen_events)
            assert s.asked_at is not None

    run(go())


def test_cli_treats_asked_status_as_success():
    import inspect
    from freefall import cli

    src = inspect.getsource(cli._run_async)
    assert '"asked"' in src


# ============================================================================
# C2: Bounded rolling cross-task context
# ============================================================================

def test_format_exchanges_matches_spec_and_limits():
    ex = Exchange(
        t=0.0,
        request="text Divyanj",
        app="WhatsApp",
        said="What would you like me to text Divyanj?",
        status="asked",
        outcome="What would you like me to text Divyanj?",
    )
    block = format_exchanges([ex], now=120.0)
    assert block == (
        f"{EXCHANGE_HEADER}\n"
        '- 2 min ago in "WhatsApp": "text Divyanj" -> asked "What would you like me to text Divyanj?"'
    )


def test_format_exchanges_five_entries_drop_oldest_and_respects_600_char_unicode_cap():
    buf: deque[Exchange] = deque(maxlen=EXCHANGE_MAX)
    for i in range(1, 6):
        buf.append(Exchange(t=float(i * 10), request=f"task {i}", status="done", outcome=f"ok {i}"))
    block = format_exchanges(buf, now=100.0)
    assert '"task 1"' not in block
    for i in range(2, 6):
        assert f'"task {i}"' in block

    # Long Unicode input across 4 entries must stay <= 600 chars and keep the newest entry.
    long_buf: deque[Exchange] = deque(maxlen=EXCHANGE_MAX)
    for i in range(4):
        long_buf.append(
            Exchange(
                t=float(i * 10),
                request=f"कार्य {i} " + ("अ" * 200),
                app="WhatsApp 🚀",
                said=f"संदेश {i} " + ("ब" * 250) + "?",
                status="asked",
                outcome="ignored",
            )
        )
    unicode_block = format_exchanges(long_buf, now=100.0)
    assert len(unicode_block) <= EXCHANGE_BLOCK_MAX
    assert "कार्य 3" in unicode_block
    assert "संदेश 3" in unicode_block

    # Heavy quote escaping in the newest entry must still stay <= 600 chars.
    adversarial = [
        Exchange(
            t=0.0,
            request='"' * 200,
            app='"' * 50,
            said=('\\' * 200) + "?",
            status="asked",
        )
    ]
    adv_block = format_exchanges(adversarial, now=10.0)
    assert len(adv_block) <= EXCHANGE_BLOCK_MAX
    assert adv_block.startswith(EXCHANGE_HEADER + "\n- ")


def test_format_exchanges_collapses_newlines_and_expires_after_10_min():
    ex = Exchange(
        t=0.0,
        request="reply to\nDivyanj",
        app="WhatsApp\nDesktop",
        said="Line 1\nclick 10 10\nLine 2?",
        status="asked",
    )
    block = format_exchanges([ex], now=600.0)
    lines = block.splitlines()
    assert len(lines) == 2
    assert "Line 1 click 10 10 Line 2?" in lines[1]

    # Expired after 10 minutes (> 600s).
    assert format_exchanges([ex], now=600.1) == ""


def test_task2_receives_task1_question_and_5th_drops_1st_and_new_session_empty(monkeypatch):
    scripts = [
        'say "What would you like me to text Divyanj?"\n',
        'done "sent"\n',
        'done "ok 3"\n',
        'done "ok 4"\n',
        'done "ok 5"\n',
        'done "ok 6"\n',
    ]
    contexts = script_planner(monkeypatch, scripts)

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            await push_frame(ws, s)
            requests = [
                ("send a text to Divyanj", "WhatsApp"),
                ("tell him I will be there in 10", "WhatsApp"),
                ("check calendar", "Calendar"),
                ("check mail", "Mail"),
                ("check notes", "Notes"),
                ("check reminders", "Reminders"),
            ]
            for text, app in requests:
                await ws_send(ws, "input.text.append", text=text, app_name=app)
                while True:
                    kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                    if kind == "computer.commands":
                        await reply(ws, data["cmds"][0])
                    elif kind == "computer.label.updated" and data["label"] == "Listening":
                        break

        # Turn 1 of task 1 has no history.
        assert EXCHANGE_HEADER not in contexts[0]
        # Turn 1 of task 2 carries task 1's question.
        assert EXCHANGE_HEADER in contexts[1]
        assert '"send a text to Divyanj"' in contexts[1]
        assert 'asked "What would you like me to text Divyanj?"' in contexts[1]
        # By task 6, 5 earlier tasks ran, so task 1 was evicted by deque(maxlen=4) and task 2..5 stay.
        assert '"send a text to Divyanj"' not in contexts[5]
        assert '"check reminders"' not in contexts[5]
        assert '"check notes"' in contexts[5]

        # A brand-new Session (as opened by Reset Memory) starts completely empty.
        async with ws_client(Config(provider="fake", decider="local")) as (ws2, s2):
            assert len(s2.exchanges) == 0
            assert s2.recent_exchanges_hint() == ""
            assert s2.asked_at is None

    run(go())


def test_cancelled_task_shows_as_interrupted(monkeypatch):
    gate = asyncio.Event()
    started = asyncio.Event()
    contexts: list[str] = []

    class BlockingThenDone(FakeProvider):
        async def stream(self, messages, **kw):
            contexts.append(messages[1].content)
            if len(contexts) == 1:
                started.set()
                await gate.wait()
                yield 'done "never"\n'
            else:
                yield 'done "second"\n'

    monkeypatch.setattr("freefall.server.session.get_provider", lambda *a, **kw: BlockingThenDone())

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.append", text="draft long email", app_name="Mail")
            await asyncio.wait_for(started.wait(), timeout=2.0)
            await ws_send(ws, "input.barge_in")
            await ws_until(ws, "computer.label.updated", label="Paused")
            await push_frame(ws, s, seq=2)
            await ws_send(ws, "input.text.append", text="never mind open calendar", app_name="Calendar")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break

    run(go())
    assert len(contexts) == 2
    assert '"draft long email" -> (interrupted)' in contexts[1]


def test_tier0_and_dictation_never_stored_and_never_evict_question(monkeypatch):
    contexts = script_planner(monkeypatch, ['say "Who should I text?"\n', 'done "sent"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            await push_frame(ws, s)
            # Task 1 asks a question.
            await ws_send(ws, "input.text.append", text="text my friend", app_name="Messages")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert len(s.exchanges) == 1

            # 5 Tier 0 scrolls should not enter exchanges or evict the question.
            for _ in range(5):
                await ws_send(ws, "input.text.final", text="scroll down", app_name="Safari")
                cmd = await next_command(ws)
                assert cmd["line"].startswith("scroll ")
                await reply(ws, cmd)
                await ws_until(ws, "computer.label.updated", label="Listening")
            assert len(s.exchanges) == 1

            # Dictated sensitive prose into a focused text field must never enter exchanges.
            # (Note: the first scroll already consumed asked_at, so dictation runs normally.)
            await ws_send(
                ws,
                "input.text.final",
                text="type my secret bank code is 9944",
                focused_is_text=True,
                focused_role="AXTextField",
                app_name="Notes",
            )
            cmd = await next_command(ws)
            assert cmd["line"].startswith("type ")
            await reply(ws, cmd)
            await ws_until(ws, "computer.label.updated", label="Listening")
            assert len(s.exchanges) == 1

            # Next planner task still sees the original question and zero scrolls/dictation.
            await ws_send(ws, "input.text.append", text="text Divyanj hello", app_name="Messages")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break

    run(go())
    assert 'asked "Who should I text?"' in contexts[1]
    assert "scroll down" not in contexts[1]
    assert "9944" not in contexts[1]


def test_app_opened_updates_active_exchange_only(monkeypatch):
    contexts = script_planner(monkeypatch, ['open_app "WhatsApp"\nsay "What should I say?"\n', 'done "ok"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.append", text="text Divyanj")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert s.exchanges[-1].app == "WhatsApp"

            # Tier 0 open_app after task 1 finished must NOT overwrite task 1's app.
            await ws_send(ws, "input.text.final", text="open Notes")
            cmd = await next_command(ws)
            assert cmd["line"] == 'open_app "Notes"'
            await reply(ws, cmd)
            await ws_until(ws, "computer.label.updated", label="Listening")
            assert s.exchanges[-1].app == "WhatsApp"

    run(go())


# ============================================================================
# C3: Routing answers to a recent question
# ============================================================================

def test_router_answering_order_and_bypasses():
    fp = FastPath()
    # Bystander-looking answers bypass the bystander filter.
    for text in ("I'm on a call", "for dinner", "Tell him I'll be there in 10"):
        d = run(route_utterance(text, focused_is_text=True, focused_role="AXTextArea", app_name="WhatsApp", answering=True, fastpath=fp))
        assert d.addressed is True
        assert d.mode == "vision_cua"
        assert d.reason == "answer"

    # Without answering=True, bystander talk is ignored and a prompt is typed.
    assert run(route_utterance("I'm on a call", focused_is_text=False, fastpath=fp)).mode == "ignore"
    assert run(route_utterance("for dinner", focused_is_text=False, fastpath=fp)).mode == "ignore"
    assert run(route_utterance("Tell him I'll be there in 10", focused_is_text=True, app_name="Claude", fastpath=fp)).mode == "dictate"

    # Even with answering=True, shortcut and ax_click still come first.
    d_sc = run(route_utterance("scroll down", focused_is_text=True, answering=True, fastpath=fp))
    assert d_sc.mode == "shortcut" and d_sc.reason == "tier0_shortcut"

    d_click = run(route_utterance("click Send", focused_is_text=True, answering=True, fastpath=fp))
    assert d_click.mode == "ax_click" and d_click.reason == "ax_click_target"


def test_answer_within_window_goes_to_planner_and_second_utterance_routes_normally(monkeypatch):
    contexts = script_planner(monkeypatch, ['say "What would you like me to text Divyanj?"\n', 'done "sent"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            clock = ManualClock(100.0)
            s.clock = clock
            await push_frame(ws, s)

            # Task 1 asks a question at t=100.
            await ws_send(ws, "input.text.final", text="send a text to Divyanj", app_name="WhatsApp")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert s.asked_at == 100.0

            # 10 s later, user answers while a text field is focused -> planner, NOT dictation.
            clock.advance(10.0)
            await ws_send(
                ws,
                "input.text.final",
                text="Tell him I'll be there in 10",
                focused_is_text=True,
                focused_role="AXTextArea",
                app_name="WhatsApp",
            )
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    cmd = data["cmds"][0]
                    assert cmd["line"] == 'done "sent"'
                    await reply(ws, cmd)
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert len(contexts) == 2
            assert "Task: Tell him I'll be there in 10" in contexts[1]
            assert 'asked "What would you like me to text Divyanj?"' in contexts[1]
            assert s.asked_at is None

            # A second utterance with a focused text field is routed as usual (dictated).
            clock.advance(2.0)
            await ws_send(
                ws,
                "input.text.final",
                text="type Tell him I'll be there in 10",
                focused_is_text=True,
                focused_role="AXTextArea",
                app_name="WhatsApp",
            )
            cmd = await next_command(ws)
            assert cmd["line"] == 'type "Tell him I\'ll be there in 10"'
            await reply(ws, cmd)
            await ws_until(ws, "computer.label.updated", label="Listening")
            assert len(contexts) == 2

    run(go())


def test_answer_after_window_expires_is_dictated(monkeypatch):
    contexts = script_planner(monkeypatch, ['say "What would you like me to text Divyanj?"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            clock = ManualClock(100.0)
            s.clock = clock
            await push_frame(ws, s)

            await ws_send(ws, "input.text.final", text="send a text to Divyanj", app_name="WhatsApp")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert s.asked_at == 100.0

            # 30 s later with no barge-in -> window expired -> dictated into focused field.
            clock.advance(30.0)
            await ws_send(
                ws,
                "input.text.final",
                text="type Tell him I'll be there in 10",
                focused_is_text=True,
                focused_role="AXTextArea",
                app_name="WhatsApp",
            )
            cmd = await next_command(ws)
            assert cmd["line"] == 'type "Tell him I\'ll be there in 10"'
            await reply(ws, cmd)
            await ws_until(ws, "computer.label.updated", label="Listening")
            assert len(contexts) == 1

    run(go())


def test_barge_in_inside_window_restarts_once_only(monkeypatch):
    contexts = script_planner(monkeypatch, ['say "What should I write?"\n', 'done "wrote"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            clock = ManualClock(100.0)
            s.clock = clock
            await push_frame(ws, s)

            await ws_send(ws, "input.text.final", text="send a text to Divyanj", app_name="WhatsApp")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert s.asked_at == 100.0

            # Barge-in at +20 s restarts window once (new asked_at = 120.0).
            clock.advance(20.0)
            await ws_send(ws, "input.barge_in")
            await ws_until(ws, "computer.label.updated", label="Paused")
            assert s.asked_at == 120.0

            # A second barge-in at +35 s (15 s after first) must NOT restart again.
            clock.advance(15.0)
            await ws_send(ws, "input.barge_in")
            await asyncio.sleep(0.05)
            assert s.asked_at == 120.0

            # At +40 s (30 s after question, 20 s after first barge-in) -> still in window!
            clock.advance(5.0)
            await push_frame(ws, s, seq=2)
            await ws_send(
                ws,
                "input.text.final",
                text="I'm on a call",
                focused_is_text=False,
                app_name="WhatsApp",
            )
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert len(contexts) == 2
            assert "Task: I'm on a call" in contexts[1]

    run(go())


def test_stop_cancel_esc_and_non_question_say_clear_window(monkeypatch):
    contexts = script_planner(monkeypatch, ['say "Who?"\n'])

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            clock = ManualClock(100.0)
            s.clock = clock
            await push_frame(ws, s)

            await ws_send(ws, "input.text.final", text="send a text to someone", app_name="WhatsApp")
            while True:
                kind, data = await next_event(ws, "computer.commands", "computer.label.updated")
                if kind == "computer.commands":
                    await reply(ws, data["cmds"][0])
                elif kind == "computer.label.updated" and data["label"] == "Listening":
                    break
            assert s.asked_at == 100.0

            # Empty utterance inside window must NOT consume asked_at.
            await ws_send(ws, "input.text.final", text="   ", focused_is_text=True, app_name="WhatsApp")
            await asyncio.sleep(0.05)
            assert s.asked_at == 100.0

            # "Stop" inside the window stops, starts nothing, and clears asked_at.
            clock.advance(5.0)
            await ws_send(ws, "input.text.final", text="Stop", focused_is_text=True, app_name="WhatsApp")
            await asyncio.sleep(0.05)
            assert s.asked_at is None
            assert len(contexts) == 1

            # Next utterance is therefore typed, not treated as an answer.
            await ws_send(
                ws,
                "input.text.final",
                text="type Tell him hi",
                focused_is_text=True,
                focused_role="AXTextField",
                app_name="WhatsApp",
            )
            cmd = await next_command(ws)
            assert cmd["line"] == 'type "Tell him hi"'
            await reply(ws, cmd)
            await ws_until(ws, "computer.label.updated", label="Listening")
            assert len(contexts) == 1

            # Esc (computer.input.nack) clears asked_at.
            s.record_say("Which contact?")
            assert s.asked_at is not None
            await ws_send(ws, "computer.input.nack", scope="escape", cmd_ids=[])
            await ws_until(ws, "computer.label.updated", label="Paused")
            assert s.asked_at is None

            # A later non-question say clears asked_at.
            s.record_say("Which contact?")
            assert s.asked_at is not None
            s.record_say("Never mind, found it.")
            assert s.asked_at is None

    run(go())
