"""Controls and shortcuts that only look, move or style must run without a question.

The decision model here always answers "hard to undo", so an `allow` proves the
gate never asked it, and the risky half proves nothing else got through.
"""
import asyncio

import pytest

from freefall.commands import Command, parse_line
from freefall.safety.gate import SafetyGate

from test_safety_tasks_capture import FakeDecider


def verdict(cmd):
    return asyncio.run(SafetyGate(FakeDecider({"risk": 4})).assess(cmd)).action


def click(label, role="AXButton", app="Dia"):
    return Command("click", {"x": 1, "y": 1, "button": "left", "count": 1}, raw="click 1 1",
                   target_label=label, role=role, app=app)


def press(keys, app="Dia"):
    cmd = parse_line(f"press {keys}")
    assert isinstance(cmd, Command), cmd
    cmd.app = app
    return cmd


@pytest.mark.parametrize("label", [
    "Files changed", "Files changed 8", "files changed (12)", "Conversation 3", "Commits 1,204", "12 commits",
    "Checks", "Issues", "Actions", "Code", "Releases", "Pull requests", "Subscriptions", "Drafts",
    "Order by date", "Sort by: Newest", "Order history", "Post history", "View post", "Reset zoom",
    "Pause", "Mute", "Close", "Close tab", "Dismiss", "Save",
])
@pytest.mark.parametrize("role", ["AXButton", "AXLink"])
def test_harmless_controls_do_not_ask(label, role):
    assert verdict(click(label, role)) == "allow"


def test_the_format_menu_does_not_ask_but_a_format_button_does():
    assert verdict(click("Format", "AXMenuItem", "Notes")) == "allow"
    assert verdict(click("Format", "AXMenuBarItem", "Notes")) == "allow"
    assert verdict(click("Format", "AXButton", "Disk Utility")) == "confirm"


@pytest.mark.parametrize("label", [
    "Files changed, delete all", "Delete files changed", "Order", "Order now", "Place order", "Order by date and pay",
    "Post", "Post comment", "Reset", "Reset all settings", "Close pull request", "Close account", "Close issue",
    "Save and send", "Save and publish", "Dismiss review", "Delete 3 commits", "Commits\nDelete", "Transfer", "Sent", "Send",
])
def test_a_harmless_word_inside_a_risky_label_still_asks(label):
    assert verdict(click(label)) == "confirm"


def test_a_harmless_label_does_not_hide_a_risky_command():
    cmd = click("Files changed")
    cmd.raw = "click Delete"
    assert verdict(cmd) == "confirm"


@pytest.mark.parametrize("keys", [
    "cmd+w", *(f"cmd+{n}" for n in range(10)), "cmd+b", "cmd+i", "cmd+u", "cmd+k", "cmd+s", "cmd+n", "cmd+o", "cmd+p",
    "cmd+,", "cmd+g", "cmd+h", "cmd+m", "cmd+shift+n", "cmd+shift+z", "cmd+shift+/", "cmd+control+f",
    "cmd+left", "cmd+right", "cmd+up", "option+left", "option+right", "shift+down", "shift+up",
])
def test_harmless_shortcuts_do_not_ask(keys):
    assert verdict(press(keys)) == "allow"


@pytest.mark.parametrize("keys, app", [
    ("cmd+q", "Dia"), ("cmd+shift+w", "Dia"), ("cmd+option+w", "Dia"), ("cmd+return", "Dia"), ("return", "Dia"),
    ("cmd+delete", "Finder"), ("cmd+shift+delete", "Finder"), ("cmd+v", "Notes"), ("cmd+shift+d", "Mail"),
    ("cmd+w", "Terminal"), ("cmd+w", "com.googlecode.iterm2"), ("control+c", "Terminal"),
    ("cmd+down", "Finder"), ("cmd+o", "Finder"), ("delete", "Finder"),
])
def test_shortcuts_that_send_delete_quit_or_run_still_ask(keys, app):
    assert verdict(press(keys, app)) == "confirm"
