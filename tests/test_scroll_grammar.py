"""Spoken scrolling: every common phrasing is a Tier 0 scroll, negations and
prose are not, and the router and the matcher agree on each one."""
from __future__ import annotations

import pytest

from skydrift.config import Config
from skydrift.fastpath import FastPath
from skydrift.router import route_utterance
from skydrift.server.session import Session
from test_review_fixes import next_event, reply
from test_tier0_and_safety import run, ws_client, ws_send, ws_until

# phrase -> dy with no earlier scroll
SCROLLS = {
    "scroll down": 360,
    "Scroll up.": -360,
    "scroll down a little more": 160,
    "Scroll down a little bit more.": 160,
    "scroll down a tiny bit": 160,
    "scroll down just a bit": 160,
    "scroll up slightly": -160,
    "Hey, can you scroll down?": 360,
    "scroll down again": 360,
    "scroll down some more": 360,
    "scroll up a bit more": -160,
    "can you just scroll down a bit more?": 160,
    "scroll down please": 360,
    "keep scrolling": 360,
    "Keep scrolling up": -360,
    "continue scrolling down": 360,
    "scroll further": 360,
    "scroll down farther": 360,
    "scroll some more": 360,
    "okay scroll down": 360,
    "Okay, scroll down.": 360,
    "now scroll up a lot": -720,
    "scroll down way down": 720,
    "scroll up far": -720,
    # The direction can also come from "way up".
    "scroll way up": -720,
    "keep scrolling way up": -720,
}

# phrase -> dy after "scroll down"
REPEATS = {
    "more": 360,
    "One more.": 360,
    "Even more": 360,
    "okay, more": 360,
    "again": 360,
    "keep going": 360,
    "A little bit more.": 160,
    "little bit more": 160,
    "just a little more": 160,
    "Back up": -360,
    "back a little bit": -360,
    "less": -360,
    "a little bit less": -160,
}

NOT_SCROLLS = [
    "don't scroll down",
    "do not scroll down",
    "never scroll down",
    "stop scrolling",
    "don't keep scrolling",
    "actually scroll down",
    "wait scroll up",
    "okay wait scroll up",
    "scroll down instead",
    "scroll to the bottom",
    "I scroll down a lot",
    "let's scroll down memory lane",
    "scroll down memory lane",
    "the scroll is slow",
    "scroll",
    "just scroll",
]


def fast_path(scrolled=""):
    now = [100.0]
    fp = FastPath(clock=lambda: now[0])
    if scrolled:
        assert fp.match(scrolled)
        now[0] += 5
    return fp, now


def mode(fp, text, **kw):
    return run(route_utterance(text, fastpath=fp, **kw)).mode


def scroll_dy(fp, text):
    result = fp.match(text)
    assert result and [c.verb for c in result.commands] == ["scroll"], text
    return result.commands[0].args["dy"]


@pytest.mark.parametrize("focused", [False, True])
@pytest.mark.parametrize("scrolled", ["", "scroll down"])
@pytest.mark.parametrize("text", SCROLLS)
def test_scroll_phrases(text, scrolled, focused):
    fp, _ = fast_path(scrolled)
    assert mode(fp, text, focused_is_text=focused) == "shortcut"
    assert scroll_dy(fp, text) == SCROLLS[text]


@pytest.mark.parametrize("text", REPEATS)
def test_repeat_phrases_need_an_earlier_scroll(text):
    fp, now = fast_path("scroll down")
    assert mode(fp, text) == "shortcut"
    assert scroll_dy(fp, text) == REPEATS[text]

    now[0] += 61
    for forgotten in (fp, fast_path()[0]):
        assert mode(forgotten, text) != "shortcut"
        assert forgotten.match(text) is None


@pytest.mark.parametrize("focused", [False, True])
@pytest.mark.parametrize("scrolled", ["", "scroll down"])
@pytest.mark.parametrize("text", NOT_SCROLLS)
def test_phrases_that_must_not_scroll(text, scrolled, focused):
    fp, _ = fast_path(scrolled)
    assert mode(fp, text, focused_is_text=focused) != "shortcut"
    assert fp.match(text) is None


def test_without_a_direction_the_last_one_counts_while_it_is_remembered():
    for text in ("keep scrolling", "scroll some more", "scroll further"):
        fp, now = fast_path("scroll up a lot")
        assert scroll_dy(fp, text) == -360
        assert scroll_dy(fp, "back up") == 360
        assert scroll_dy(fp, text) == 360  # "back up" turned around
        assert scroll_dy(fp, "scroll up") == -360
        now[0] += 60
        assert scroll_dy(fp, text) == -360
        now[0] += 61
        assert scroll_dy(fp, text) == 360
    fp, _ = fast_path("zoom out")
    assert scroll_dy(fp, "keep scrolling") == 360


def test_scroll_fillers_do_not_widen_other_shortcuts():
    """Dictated prose such as "just copy that" must be typed, not become cmd+c."""
    for text in ("just copy that", "okay undo", "now reload", "so go back"):
        fp, _ = fast_path("scroll down")
        assert mode(fp, text, focused_is_text=True, app_name="Claude") == "dictate"
        assert fp.match(text) is None


def test_background_talk_is_still_ignored():
    for text in ("so my coffee got cold", "yeah I'll be right there", "I need one more coffee", "okay back up the truck"):
        fp, _ = fast_path("scroll down")
        assert mode(fp, text) == "ignore"


def test_repeated_scrolling_in_a_session_never_calls_the_planner(monkeypatch):
    planned, outcomes = [], []
    direct = Session._run_direct_commands

    async def recorded(self, commands, gen, **kw):
        outcomes.extend(await direct(self, commands, gen, **kw))
        return outcomes

    monkeypatch.setattr(Session, "_run_direct_commands", recorded)
    monkeypatch.setattr("skydrift.server.session.get_provider", lambda *a, **kw: planned.append(a))

    async def go():
        async with ws_client(Config(provider="fake", decider="local")) as (ws, s):
            said = ["scroll down"] * 5 + ["Scroll down a little bit more.", "one more", "keep scrolling", "back up"]
            for text in said:
                await ws_send(ws, "input.text.final", text=text)
                cmd = (await ws_until(ws, "computer.commands"))["cmds"][0]
                assert cmd["line"].startswith("scroll "), text
                await reply(ws, cmd)
                event = await next_event(ws, "computer.label.updated", "error")
                assert event == ("computer.label.updated", {"label": "Listening"}), text
            assert s.tasks.list() == []
            assert len(outcomes) == len(said) and all(o.endswith("(ok)") for o in outcomes), outcomes

    run(go())
    assert planned == []
