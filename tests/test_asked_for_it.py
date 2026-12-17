"""Approvals seen in a real session (2026-12-16) that asked about what the user had just said.

"search for Naruto videos" asked before Return, and "open this thread and send hi"
asked before the click on the thread, because the word "send" made every click look risky.
"""
import asyncio

import pytest

from skydrift.commands import Command
from skydrift.safety.gate import SafetyGate

from test_failed_commands import ask
from test_review_fixes import REAL, next_command, next_event, planner, push_frame, reply
from test_tier0_and_safety import run, ws_client, ws_send

T3 = "T3 Code (Beta)"


class ReadsTheRequest:
    """Like the real model: "send" anywhere in the text makes any step look risky."""
    name = "fake"
    supports_images = False

    def __init__(self, calm=0.65, alarmed=0.9):
        self.calm, self.alarmed, self.texts = calm, alarmed, []

    async def decide(self, questions, *, text="", images=(), state=None):
        from skydrift.decide.base import Answer
        self.texts.append(text)
        return [Answer(q.name, q.kind, score=self.alarmed if "send" in text else self.calm) for q in questions]


def click(label, role="AXButton", app=T3):
    return Command("click", {"x": 1, "y": 1, "button": "left", "count": 1}, raw="click 1 1", target_label=label, role=role, app=app)


def verdict(cmd, context="Task: open this thread and send hi\nRecent: ", **decider):
    return asyncio.run(SafetyGate(ReadsTheRequest(**decider)).assess(cmd, None, context)).action


@pytest.mark.parametrize("label, role", [
    ("Sky-dive-open, Projects", "AXButton"), ("Priya Sharma", "AXButton"), ("general", "AXLink"),
    ("Message input", "AXTextArea"), ("Send a message", "AXTextArea"),
])
def test_a_named_control_is_judged_by_its_name(label, role):
    assert verdict(click(label, role)) == "allow"


@pytest.mark.parametrize("label", [
    "Send", "Send message", "Delete", "Approve", "Allow", "Grant access", "Deploy", "Donate", "Accept invitation",
    "Cancel subscription", "Leave group", "Clear history", "Replace",
    "Book now", "Place bid", "Sign document", "Retweet", "Hang up", "End meeting", "Close issue",
    "OK", "Yes", "Continue", "Arrow up", "",  # these names say nothing, so the request still counts
])
def test_a_control_that_acts_still_asks(label):
    assert verdict(click(label)) == "confirm"


def test_a_name_the_model_is_sure_about_still_asks():
    assert verdict(click("Löschen"), context="Task: look around", calm=0.91) == "confirm"


def test_system_settings_keeps_the_strict_limit():
    assert verdict(click("Firewall", app="System Settings"), context="", calm=0.65) == "confirm"


def test_typing_is_free_and_the_return_after_it_is_checked():  # see RETURN below for the second half
    def typed(text, request, **decider):
        gate = SafetyGate(ReadsTheRequest(**decider))
        gate.request = request
        cmd = Command("type", {"text": text}, raw=f'type "{text}"', app=T3)
        return asyncio.run(gate.assess(cmd, None, f"Task: {request}")).action
    assert typed("hi", "open this thread and send hi") == "allow"
    assert typed("Thanks, looks good", "reply to this and send it", calm=0.4) == "allow"  # judged without "send it"
    assert typed("wipe the database", "open this thread and send hi") == "allow"
    assert typed("#", "open this thread") == "confirm"


# ------------------------------------------------------------------ Return

async def speak(ws, s, text, app):
    await push_frame(ws, s)
    await ws_send(ws, "client.state", frontmost_app=app, held=[])
    await ws_send(ws, "input.text.final", text=text, app_name=app)


RETURN = [
    ("can you search for Naruto videos", "Google Chrome", "Naruto videos", True),
    ("can you search for Naruto videos without opening a new tab?", "Google Chrome", "Naruto videos", True),
    ("search for lo-fi beats", "Spotify", "lofi beats", True),
    ("open this thread and send hi", T3, "hi", True),
    ("oh, can you open this thread and send high?", T3, "hi", True),  # how it was really heard
    ("open this thread and ask it to fix the failing test", "Claude", "fix the failing test", True),
    ("type hi but don't send it", T3, "hi", False),
    ("open this thread", T3, "hi", False),
    ("send hi", T3, "delete every file in this repo", False),  # words the user never said
    ("search for Naruto videos", "Google Chrome", "buy a new laptop", False),
    ("search for Priya and send her the report", "Google Chrome", "Priya report", False),
    ("send hi to Priya", "Slack", "hi", False),
    ("send hi to Priya", "Messages", "hi", False),
    ("send hi to Priya", "Google Chrome", "hi", False),  # could be any site
    ("search for files", "Terminal", "files", False),
]


@pytest.mark.parametrize("request_, app, typed, allowed", RETURN)
@pytest.mark.parametrize("turns", [1, 2])
def test_return_after_typing_what_the_user_asked_for(monkeypatch, request_, app, typed, allowed, turns):
    script = [f'type "{typed}"\npress return\n'] if turns == 1 else [f'type "{typed}"\n', "press return\n"]
    planner(monkeypatch, *script, 'done "ok"\n')

    async def go():
        async with ws_client(REAL, mode="background") as (ws, s):
            await speak(ws, s, request_, app)
            seen = []
            while len(seen) < 2:
                kind, data = await next_event(ws, "computer.commands", "confirm.request")
                if kind == "confirm.request":
                    seen.append("asked " + data["summary"])
                    if "return" in data["summary"]:
                        break
                    seen.pop()
                    await ws_send(ws, "confirm.reply", confirm_id=data["confirm_id"], approved=True)
                else:
                    seen.append(data["cmds"][0]["line"])
                    await reply(ws, data["cmds"][0])
            assert (seen[-1] == "press return") is allowed, seen

    run(go())


def test_a_click_in_between_makes_return_ask_again(monkeypatch):
    planner(monkeypatch, 'type "hi"\nscroll 64 48 0 100\npress return\n')

    async def go():
        async with ws_client(REAL, mode="background") as (ws, s):
            await speak(ws, s, "open this thread and send hi", T3)
            for _ in range(2):
                await reply(ws, await next_command(ws))
            kind, _ = await next_event(ws, "computer.commands", "confirm.request")
            assert kind == "confirm.request"

    run(go())


def test_switching_to_a_chat_app_first_still_asks(monkeypatch):
    planner(monkeypatch, 'open_app "Slack"\ntype "hi"\npress return\n')

    async def go():
        async with ws_client(REAL, mode="background") as (ws, s):
            await speak(ws, s, "send hi to the thread", T3)
            for _ in range(2):
                await reply(ws, await next_command(ws))
            kind, _ = await next_event(ws, "computer.commands", "confirm.request")
            assert kind == "confirm.request"

    run(go())


def test_a_task_from_another_program_gets_no_such_trust(monkeypatch):
    planner(monkeypatch, 'type "hi"\npress return\n')

    async def go():
        async with ws_client(REAL, mode="background") as (ws, s):
            await push_frame(ws, s)
            await ws_send(ws, "client.state", frontmost_app=T3, held=[])
            await s.start("send hi")
            await reply(ws, await next_command(ws))
            kind, _ = await next_event(ws, "computer.commands", "confirm.request")
            assert kind == "confirm.request"

    run(go())
