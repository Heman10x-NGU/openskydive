"""A command that fails goes back to the planner, which looks again and tries
another way. A refusal, a takeover, or a Mac that can't act still ends the task."""
import asyncio

import pytest

from test_review_fixes import REAL, next_command, next_event, planner, push_frame, reply
from test_tier0_and_safety import run, ws_client, ws_send, ws_until


async def ask(ws, s, text="show my inbox"):
    await push_frame(ws, s)
    await ws_send(ws, "input.text.append", text=text)


async def ended(ws):
    kind, data = await next_event(ws, "error", "computer.commands")
    assert kind == "error", data
    return data["code"]


@pytest.mark.parametrize("error", [
    "ax_uncertain", "no_window", "open_failed", "no_target_app", "target_changed", "app_not_installed",
    "off_target_window: blocked by another app's window",
    "own_control: OpenSkydive's own Stop or Confirm button covers that point", "bad_command: unknown key",
])
def test_the_planner_tries_again_after_a_failed_command(monkeypatch, error):
    seen = planner(monkeypatch, "scroll 64 48 0 300\nwait 9\n", "wait 1\n", 'done "ok"\n')

    async def go():
        async with ws_client(capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            await reply(ws, await next_command(ws), error)
            assert (await next_command(ws))["line"] == "wait 1"  # never "wait 9", planned before the failure
            assert error in seen[1]
            assert "The user interrupted" not in seen[1]

    run(go())


def test_a_click_that_may_have_worked_is_not_repeated_blindly(monkeypatch):
    seen = planner(monkeypatch, "scroll 64 48 0 300\n", "wait 1\n", 'done "ok"\n')

    async def go():
        async with ws_client(capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            await reply(ws, await next_command(ws), "ax_uncertain")
            await next_command(ws)
            assert "It may have worked anyway" in seen[1]

    run(go())


@pytest.mark.parametrize("error", [
    "cancelled", "mode_unavailable", "no permission to post events (Accessibility)", "something_new",
])
def test_a_stop_or_a_mac_that_cannot_act_ends_the_task(monkeypatch, error):
    seen = planner(monkeypatch, "scroll 64 48 0 300\n", "wait 1\n")

    async def go():
        async with ws_client(capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            await reply(ws, await next_command(ws), error)
            assert await ended(ws) == "stopped"
            assert len(seen) == 1

    run(go())


def test_your_no_ends_the_task(monkeypatch):
    seen = planner(monkeypatch, "press cmd+q\n", "wait 1\n")

    async def go():
        async with ws_client(REAL, mode="background", capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            c = await ws_until(ws, "confirm.request")
            await ws_send(ws, "confirm.reply", confirm_id=c["confirm_id"], approved=False)
            assert await ended(ws) == "stopped"
            assert len(seen) == 1

    run(go())


def test_three_failures_in_a_row_end_the_task(monkeypatch):
    seen = planner(monkeypatch, "scroll 64 48 0 300\n")

    async def go():
        async with ws_client(capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            for _ in range(3):
                await reply(ws, await next_command(ws), "no_window")
            assert await ended(ws) == "stopped"
            assert len(seen) == 3

    run(go())


def test_a_success_starts_the_count_again(monkeypatch):
    seen = planner(monkeypatch, *["scroll 64 48 0 300\n"] * 5, 'done "ok"\n')

    async def go():
        async with ws_client(capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            for error in ("no_window", "no_window", "", "no_window", "no_window"):
                await reply(ws, await next_command(ws), error)
            assert (await next_command(ws))["line"] == 'done "ok"'
            assert len(seen) == 6

    run(go())


FILES = {"app": "Dia", "elements": [{"role": "AXButton", "title": "Files changed", "x": 10, "y": 10, "w": 60, "h": 20}]}


@pytest.mark.parametrize("error, looks_again", [
    ("stale_target", True), ("target_changed", True), ("off_target_window: blocked by another app's window", True),
    ("no_target_app", True),
    ("ax_uncertain", False),  # it may have worked, so a second click could undo it
    ("own_control: OpenSkydive's own Stop or Confirm button covers that point", False),
])
def test_a_spoken_click_that_fails_goes_to_the_planner(monkeypatch, error, looks_again):
    seen = planner(monkeypatch, 'done "ok"\n')

    async def go():
        async with ws_client() as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.final", text="click Files changed", app_name="Dia", ax_snapshot=FILES)
            cmd = await next_command(ws)
            assert cmd["line"] == "click 40 20"
            await reply(ws, cmd, error)
            kind, data = await next_event(ws, "error", "computer.commands")
            assert kind == ("computer.commands" if looks_again else "error"), data
            assert len(seen) == looks_again

    run(go())


def test_a_refused_spoken_click_does_not_go_to_the_planner(monkeypatch):
    seen = planner(monkeypatch, 'done "ok"\n')
    snapshot = {"app": "Dia", "elements": [{**FILES["elements"][0], "title": "Delete"}]}

    async def go():
        async with ws_client(REAL, mode="background") as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "input.text.final", text="click Delete", app_name="Dia", ax_snapshot=snapshot)
            c = await ws_until(ws, "confirm.request")
            await ws_send(ws, "confirm.reply", confirm_id=c["confirm_id"], approved=False)
            await ws_until(ws, "computer.label.updated", label="Listening")
            await asyncio.sleep(0.1)
            assert seen == []

    run(go())


@pytest.mark.parametrize("error, waits", [("no_window", False), ("ax_uncertain", True)])
def test_only_a_click_that_may_have_worked_waits_for_the_screen(monkeypatch, error, waits):
    planner(monkeypatch, "scroll 64 48 0 300\n", "wait 1\n", 'done "ok"\n')

    async def go():
        async with ws_client(REAL, mode="background", capabilities=["live"]) as (ws, s):
            await ask(ws, s)
            await reply(ws, await next_command(ws), error)
            start = asyncio.get_running_loop().time()
            await next_command(ws)
            assert (asyncio.get_running_loop().time() - start > 1) is waits

    run(go())
