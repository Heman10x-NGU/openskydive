"""Safety gate: allow / confirm / deny every command before it runs.

Order of checks:
1. Hard deny rules (dangerous shell text, typing into a terminal like `sudo`).
2. Always-confirm rules (key combos that delete or quit).
3. Decider `risk` score for mutating commands, with a timeout; the offline
   heuristic answers if the decider is slow or fails. Dictation into a focused
   text field skips this step: its words are prose, and nothing is submitted.
A low risk score never overrides rules 1-2.

In dry-run nothing is injected, so `confirm` verdicts are reported as
"would ask" and the run continues. In live mode the user is asked in the
terminal and a missing answer counts as "no".
"""
from __future__ import annotations

import asyncio
import re
import time
from dataclasses import dataclass
from typing import Awaitable, Callable

from ..commands import Command
from ..decide import base as q
from ..decide.base import Answer, Decider
from ..decide.local import LocalDecider
from ..types import Frame

DENY_TEXT = re.compile(
    r"(rm\s+-[a-z]*r[a-z]*f|rm\s+-[a-z]*f[a-z]*r|\bsudo\b|\bmkfs\b|\bdd\s+if=|:\(\)\s*\{|"
    r"curl[^|]*\|\s*(ba|z)?sh|wget[^|]*\|\s*(ba|z)?sh|\bdiskutil\s+erase|csrutil\s+disable)",
    re.I,
)
# Covers every word LocalDecider.RISKY flags (DENY_TEXT has the shell ones), so a
# decider that scores a button low never drops a confirmation the built-in rules ask for.
RISKY_LABEL = re.compile(
    r"\b(delete|remove|erase|trash|send|sent|submit|buy|purchase|pay|payment|checkout|check\s+out|"
    r"order|transfer|wire|publish|post|tweet|confirm|unsubscribe|uninstall|format|quit|reset|"
    r"drop\s+table|permanently|sign\s*out|log\s*out)\b",
    re.I,
)
# Focused roles the client reports as text fields (AXNode.textRoles in AX.swift).
# A password field reports AXSecureTextField, so it is not one of them.
TEXT_FIELD_ROLES = frozenset({"AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"})
SENSITIVE_TYPE_APPS = frozenset({
    "terminal",
    "iterm2",
    "warp",
    "ghostty",
    "alacritty",
    "kitty",
    "wezterm",
    "hyper",
    "system settings",
    # A session's target app may be named by bundle id.
    "com.apple.terminal",
    "com.googlecode.iterm2",
    "dev.warp.warp-stable",
    "com.mitchellh.ghostty",
    "org.alacritty",
    "net.kovidgoyal.kitty",
    "com.github.wez.wezterm",
    "co.zeit.hyper",
    "com.apple.systempreferences",
})
CONFIRM_COMBOS = [
    {"cmd", "delete"},
    {"cmd", "shift", "delete"},
    {"cmd", "option", "delete"},
    {"cmd", "q"},
    {"cmd", "w"},
    {"cmd", "return"},
    {"cmd", "option", "escape"},
    {"cmd", "control", "q"},
]
SAFE_KEYS = {"up", "down", "left", "right", "tab", "escape", "pageup", "pagedown", "home", "end", "space"}
# Navigation / clipboard / view combos that cannot send, delete or buy anything.
SAFE_COMBOS = [
    {"cmd", "l"}, {"cmd", "t"}, {"cmd", "f"}, {"cmd", "c"}, {"cmd", "a"}, {"cmd", "z"},
    {"cmd", "space"}, {"cmd", "tab"}, {"cmd", "shift", "t"}, {"cmd", "r"}, {"cmd", "["}, {"cmd", "]"},
    {"cmd", "="}, {"cmd", "-"}, {"shift", "tab"}, {"cmd", "shift", "tab"}, {"control", "tab"},
]
CHECK_VERBS = {"click", "double", "drag", "type", "press"}
MAX_LABEL = 80  # characters of a control's name the decider reads


@dataclass
class Verdict:
    action: str  # allow | confirm | deny
    reason: str = ""
    risk: float | None = None  # normalized 0..1
    decision_ms: float | None = None
    backend: str = ""


def is_sensitive_app(name: str | None) -> bool:
    """Terminals and System Settings: text typed there can change the system."""
    return (name or "").strip().lower().removesuffix(".app") in SENSITIVE_TYPE_APPS


def is_field_dictation(cmd: Command) -> bool:
    """Text for a focused text field of a known app. Only dictation knows its
    focused role: a planner writes `type` without one."""
    return cmd.verb == "type" and cmd.role in TEXT_FIELD_ROLES and bool(cmd.app.strip())


def describe_action(cmd: Command) -> str:
    """The command in the words a decider reads best: `click the "Bold" button in Notes`."""
    words = cmd.raw
    label = " ".join((cmd.target_label or "").split())[:MAX_LABEL]
    if label and cmd.verb in {"click", "double"}:
        role = re.sub(r"(?<=[a-z])(?=[A-Z])", " ", (cmd.role or "").removeprefix("AX")).lower()
        verb = "double-click" if cmd.verb == "double" else "click"
        words = f'{verb} the "{label}" {role}'.rstrip()
    return f"{words} in {cmd.app}" if cmd.app else words


def normalized_score(a: Answer, levels: int) -> float | None:
    if a.score is None:
        return None
    s = float(a.score)
    if levels > 1:
        s = s / (levels - 1)
    return max(0.0, min(1.0, s))


class SafetyGate:
    def __init__(
        self,
        decider: Decider | None = None,
        *,
        threshold: float = 0.6,
        timeout_s: float = 2.5,
        mode: str = "mutating",
        levels: int = len(q.RISK_CRITERIA),
        confirm: Callable[[Command, Verdict], Awaitable[bool]] | None = None,
        live: bool = False,
    ):
        self.decider = decider
        self.fallback = LocalDecider()
        self.threshold = threshold
        self.timeout_s = timeout_s
        self.mode = mode
        self.levels = levels
        self.confirm = confirm
        self.live = live
        self.held: set[str] = set()

    def rule_check(self, cmd: Command) -> Verdict | None:
        raw = cmd.raw or ""
        label = cmd.target_label or ""
        if DENY_TEXT.search(raw) or (label and DENY_TEXT.search(label)):
            return Verdict("deny", "dangerous shell text")
        if cmd.verb == "type":
            text = cmd.args.get("text", "")
            if DENY_TEXT.search(text):
                return Verdict("deny", "dangerous shell text")
            if "\n" in text or "\r" in text:
                return Verdict("confirm", "type contains newline")
            if is_sensitive_app(cmd.app):
                return Verdict("confirm", f"typing into sensitive app {cmd.app!r}")
        if cmd.verb == "drag" or (cmd.verb == "hold" and cmd.args["key"] != "mouse"):
            return Verdict("confirm", "persistent input or drag")
        if cmd.verb in {"click", "double", "press"}:
            if label and RISKY_LABEL.search(label):
                return Verdict("confirm", f"risky target label {label!r}")
            if cmd.verb in {"click", "double"} and RISKY_LABEL.search(raw):
                return Verdict("confirm", f"risky target in {raw!r}")
        if cmd.verb == "press":
            keys = {k.removeprefix("right") if k.startswith("right") and k != "right" else k
                    for k in cmd.args["keys"]}
            if {"cmd", "v"} <= keys or {"control", "v"} <= keys:
                return Verdict("confirm", "clipboard contents are unknown")
            if any(c <= keys for c in CONFIRM_COMBOS):
                return Verdict("confirm", f"irreversible key combo {'+'.join(cmd.args['keys'])}")
            if keys == {"return"} and cmd.role != "AXSearchField":
                return Verdict("confirm", "bare return outside search field")
        return None

    def needs_risk_check(self, cmd: Command) -> bool:
        if self.mode != "off" and cmd.verb == "hold" and cmd.args.get("key") == "mouse":
            return True  # a button press, same risk as a click
        if self.mode == "off" or cmd.verb not in CHECK_VERBS:
            return False
        if cmd.verb == "press":
            keys = set(cmd.args["keys"])
            return not (keys <= SAFE_KEYS or keys in SAFE_COMBOS)
        # rule_check has already stopped shell text, newlines and sensitive apps.
        return not is_field_dictation(cmd)

    async def risk(self, cmd: Command, frame: Frame | None, context: str) -> tuple[float | None, float, str]:
        question = q.risk(self.levels)
        text = f"Proposed action: {describe_action(cmd)}\n{context}".strip()
        images = [frame] if frame is not None else []
        t0 = time.perf_counter()
        answers = None
        backend = ""
        if self.decider is not None:
            try:
                answers = await asyncio.wait_for(
                    self.decider.decide([question], text=text, images=images), timeout=self.timeout_s
                )
                backend = getattr(self.decider, "name", "decider")
            except Exception as exc:
                backend = f"local (decider failed: {type(exc).__name__})"
        if answers is None:
            answers = await self.fallback.decide([question], text=text)
            backend = backend or "local"
        ms = (time.perf_counter() - t0) * 1000
        return normalized_score(answers[0], self.levels), ms, backend

    async def assess(self, cmd: Command, frame: Frame | None = None, context: str = "") -> Verdict:
        """Rules + risk score, no user interaction. Safe to run concurrently for
        several streamed commands so risk latency overlaps model writing.

        Hard invariant: a decider may ONLY escalate (allow -> confirm),
        NEVER downgrade a rule verdict (confirm/deny stays confirm/deny).
        """
        v = self.rule_check(cmd)
        if v is not None and v.action in {"deny", "confirm"}:
            return v
        if self.needs_risk_check(cmd):
            score, ms, backend = await self.risk(cmd, frame, context)
            if score is not None and score >= self.threshold:
                return Verdict("confirm", f"risk {score:.2f} >= {self.threshold}", score, ms, backend)
            return Verdict("allow", "", score, ms, backend)
        return v or Verdict("allow")

    async def check(self, cmd: Command, frame: Frame | None = None, context: str = "") -> Verdict:
        return await self.finalize(cmd, await self.assess(cmd, frame, context))

    def ordered_verdict(self, cmd: Command, v: Verdict) -> Verdict:
        # Assessments run concurrently. Only here do we know what ran before this line.
        if v.action == "allow" and (cmd.verb == "hold" or (
            self.held and cmd.verb in CHECK_VERBS | {"move", "scroll"}
        )):
            return Verdict("confirm", "held input: " + ", ".join(sorted(self.held)) if self.held else "hold mouse")
        return v

    async def finalize(self, cmd: Command, v: Verdict) -> Verdict:
        """Ask the user for confirmation in command order."""
        v = self.ordered_verdict(cmd, v)
        if v.action == "confirm" and self.live:
            ok = False
            if self.confirm is not None:
                try:
                    ok = await self.confirm(cmd, v)
                except Exception:
                    ok = False
            if ok:
                v.action, v.reason = "allow", v.reason + " (confirmed by user)"
            else:
                v.action, v.reason = "deny", v.reason + " (not confirmed)"
        if v.action != "deny":
            if cmd.verb == "hold":
                self.held.add(cmd.args["key"])
            elif cmd.verb == "release":
                if cmd.args["key"] == "all":
                    self.held.clear()
                else:
                    self.held.discard(cmd.args["key"])
        return v


async def terminal_confirm(cmd: Command, verdict: Verdict) -> bool:
    prompt = f"\n[confirm] {cmd.raw}  ({verdict.reason}). Run it? [y/N] "
    try:
        answer = await asyncio.wait_for(asyncio.to_thread(input, prompt), timeout=60)
    except Exception:
        return False
    return answer.strip().lower() in {"y", "yes"}
