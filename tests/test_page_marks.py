"""Marking words of a page, and opening a page beside it."""
import pytest
from test_demo_session import CAPS, DIA
from test_review_fixes import REAL, next_event, planner, reply
from test_second_session import speak
from test_tier0_and_safety import run, ws_client

from skydrift.brain.prompt import system_prompt
from skydrift.commands import Command, parse_line
from skydrift.safety.gate import SafetyGate
from skydrift.server import dispatch


@pytest.mark.parametrize("line,args", [
    ('highlight "agents wait for work"', {"text": "agents wait for work"}),
    ('highlight "agents wait for work" "Main idea"', {"text": "agents wait for work", "note": "Main idea"}),
    ('highlight "he said \\"wait\\" twice"', {"text": 'he said "wait" twice'}),
    ('open_beside "https://excalidraw.com"', {"url": "https://excalidraw.com"}),
])
def test_the_lines_parse(line, args):
    cmd = parse_line(line)
    assert isinstance(cmd, Command) and cmd.args == args and cmd.verb == line.split()[0]


@pytest.mark.parametrize("line", ["highlight", 'highlight ""', 'highlight "a" "b" "c"', 'highlight "ab"', "open_beside", 'open_beside "file:///etc/passwd"',
                                  'open_beside "javascript:alert(1)"', f'highlight "{"x" * 3000}"'])
def test_bad_lines_are_rejected(line):
    assert not isinstance(parse_line(line), Command)


def test_prose_is_not_a_command():
    assert not isinstance(parse_line("Highlight the main idea of the paper"), Command)


def test_an_unsafe_address_is_refused():
    v = SafetyGate().rule_check(Command("open_beside", {"url": "file:///etc/passwd"}, raw="open_beside"))
    assert v is not None and v.action == "deny"


def test_they_reach_the_app_and_a_miss_is_tried_again(monkeypatch):
    seen = planner(monkeypatch, 'highlight "agents never sleep" "Main idea"\n', 'highlight "agents that never sleep"\ndone "ok"\n')

    async def go():
        async with ws_client(REAL, mode="background", capabilities=CAPS) as (ws, s):
            await speak(ws, s, "highlight the main idea", DIA)
            out = []
            while not out or not out[-1]["line"].startswith("done"):
                kind, data = await next_event(ws, "computer.commands", "confirm.request")
                assert kind == "computer.commands", data
                out.append(data["cmds"][0])
                await reply(ws, out[-1], "text_not_found: copy the words" if len(out) == 1 else "")
            return out

    cmds = run(go())
    assert cmds[0]["verb"] == "highlight" and cmds[0]["args"] == {"text": "agents never sleep", "note": "Main idea"}
    assert cmds[1]["args"] == {"text": "agents that never sleep"} and "text_not_found" in str(seen[1])


def test_a_browser_that_cannot_split_goes_to_the_planner(monkeypatch):
    seen = planner(monkeypatch, 'done "ok"\n')

    async def go():
        async with ws_client(REAL, mode="background", capabilities=CAPS) as (ws, s):
            await speak(ws, s, "split this tab and open Excalidraw", DIA)
            _, data = await next_event(ws, "computer.commands")
            cmd = data["cmds"][0]
            await reply(ws, cmd, "no_split: this app cannot open a split view now")
            await next_event(ws, "computer.commands")
            return cmd

    cmd = run(go())
    assert cmd["verb"] == "open_beside" and cmd["args"] == {"url": "https://excalidraw.com"} and seen


def test_the_errors_can_be_retried_and_the_planner_knows_the_lines():
    assert {"text_not_found", "no_word_places", "no_split"} <= dispatch.RETRY_ERRORS
    prompt = system_prompt()
    for words in ('highlight "', "open_beside", "arxiv.org", "Internet Archive"):
        assert words in prompt


def test_dangerous_words_on_a_page_can_be_marked():
    """A mark only draws; typing the same words stays refused."""
    from skydrift.commands import parse_line

    gate = SafetyGate()
    assert gate.rule_check(parse_line('highlight "run sudo rm -rf / only as a last resort"')) is None
    assert gate.rule_check(parse_line('type "sudo rm -rf /"')).action == "deny"


def test_a_split_for_another_browser_does_not_open_in_this_one():
    from skydrift.fastpath import FastPath

    res = FastPath().match("split the window and open excalidraw in chrome", app="Dia")
    assert res is None or all(c.verb != "open_beside" for c in res.commands)
