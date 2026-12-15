"""One-button utterance router: bystander filter (`addressed_to_agent`),
4-way intent routing (`dictate | shortcut | ax_click | vision_cua`), and
dictation filler/self-correction cleanup.
"""
from __future__ import annotations

import asyncio
import re
from dataclasses import dataclass

from .decide import base as dq
from .decide.base import Decider
from .fastpath import FastPath

# Explicit imperatives, commands, wake words, or direct computer actions.
IMPERATIVE_RE = re.compile(
    r"^\s*(?:hey\s+(?:mac|freefall|skydive|openskydive)|freefall|skydive|openskydive|"
    r"please|can\s+you|could\s+you|would\s+you|help\s+me|don['’]?t|do\s+not|stop|cancel|"
    r"click|press|tap|focus|double\s*click|right\s*click|hover|move|drag|"
    r"scroll|open|launch|switch\s+to|close|reopen|bring\s+(?:it|that)\s+back|"
    r"new\s+tab|go\s+back|go\s+forward|find|copy|paste|undo|redo|reload|refresh|"
    r"zoom|make\s+(?:the\s+)?(?:font|text)|font\s+(?:bigger|smaller)|"
    r"left\s+half|right\s+half|maximize|tile|snap|type|write|search|show|hide|"
    r"resume|continue|whenever\s+i\s+say|more|a\s+little\s+more|a\s+bit\s+more|"
    r"less|a\s+little\s+less|a\s+bit\s+less|too\s+much|again|keep\s+going|"
    r"read|summarize|explain|check|look\s+at|play|pause|delete|remove|send|submit|save|select|box|label)\b",
    re.I,
)

QUESTION_START_RE = re.compile(
    r"^\s*(?:what|where|who|why|how|which|when|is\s+this|is\s+there|are\s+there|"
    r"does\s+this|do\s+i|can\s+this|tell\s+me)\b",
    re.I,
)

BYSTANDER_RE = re.compile(
    r"(?:^\s*(?:hey\s+guys|hi\s+guys|what'?s\s+up\s+(?:guys|everyone|chat|y'?all)|"
    r"welcome\s+back|haha+|hehe+|lol|lmao|oh\s+(?:wow|man|no|yeah|really)|"
    r"yeah\s+i(?:'ll|'m|\s+will|\s+know)|sure\s+thing|one\s+sec(?:ond)?|hold\s+on|"
    r"be\s+right\s+there|i'?ll\s+be\s+right\s+there|call\s+you\s+back|talk\s+to\s+you\s+later|"
    r"thanks\s+(?:mom|dad|babe|bro|dude|man|guys)|sorry\s+(?:guys|about\s+that))\b|"
    r"\b(?:welcome\s+back\s+to\s+the\s+stream|on\s+a\s+call|for\s+dinner|see\s+you\s+guys)\b)",
    re.I,
)

# Said into a focused text field, these are still commands, never prose.
WAKE_RE = re.compile(r"^\s*(?:hey\s+(?:mac|freefall|skydive|openskydive)|skydive|openskydive)\b", re.I)
_SCREEN_THING = r"(?:page|screen|window|tab|article|document|app|dialog|website|site)"
FOCUSED_COMMAND_RE = re.compile(
    # Names something on the screen, so a polite prefix leaves no doubt.
    r"^\s*(?:(?:please|can\s+you|could\s+you)\s+)?(?:"
    rf"(?:summari[sz]e|explain|describe|translate|read)\s+(?:this|the|my)\s+(?:current\s+|whole\s+)?{_SCREEN_THING}\b|"
    rf"(?:close|minimi[sz]e|hide)\s+(?:this|the|my)\s+(?:current\s+)?{_SCREEN_THING}\b|"
    r"take\s+a\s+screenshot\b|"
    r"copy\s+(?:(?:a|this|that|the)\s+)?region\b|"
    r"draw\s+(?:a|the)\s+(?:box|rectangle)\b"
    # Looser wordings count only when the utterance starts with them.
    r")|^\s*(?:"
    r"(?:summari[sz]e|explain|describe|translate)\s+(?:this|that|it)\s*[.!?]*$|"
    r"what(?:'s|\s+is)\s+on\s+(?:my|this|the)\s+screen\b|"
    r"quit\s+\S|"
    r"search\s+(?:(?:the\s+web|google|youtube|online)\s+)?for\s+\S|"
    r"(?:open|launch)\s+(?!to\b|for\b|until\b|till\b|source\b|questions?\b|issues?\b)\S|"
    r"(?:play|pause)(?:\s+\S|\s*[.!?]*$)|"
    r"label\s+\S"
    r")",
    re.I,
)

# Dictation cleanup patterns.
DISFLUENCY_RE = re.compile(r"\b(?:um+|uh+|er+|ah+|hmm+)\b(?:[,\s]+|$)", re.I)
LEADING_FILLER_RE = re.compile(r"^\s*(?:you\s+know|like)\s*,\s*", re.I)
SCRATCH_THAT_RE = re.compile(r"\bscratch\s+that\b[,.!?\s]*", re.I)
SELF_CORRECTION_RE = re.compile(
    r"^(.*?)(\b[\w'-]+)\s*[,;—-]?\s*\b(?:wait\s+no|no\s+wait|actually\s+no|actually\s+make\s+that|make\s+that|i\s+mean|sorry)\b\s*[,;—-]?\s*(.+)$",
    re.I,
)


@dataclass
class RouteDecision:
    addressed: bool
    mode: str  # "ignore" | "dictate" | "shortcut" | "ax_click" | "vision_cua"
    text: str
    reason: str = ""


def clean_dictation(text: str) -> str:
    """Remove speech fillers and apply simple spoken self-corrections cleanly."""
    s = (text or "").strip()
    if not s:
        return ""
    s = DISFLUENCY_RE.sub("", s)
    s = LEADING_FILLER_RE.sub("", s)

    # Handle "scratch that": drop the preceding clause before "scratch that".
    if SCRATCH_THAT_RE.search(s):
        parts = SCRATCH_THAT_RE.split(s)
        kept = []
        for idx, part in enumerate(parts):
            part = part.strip()
            if idx < len(parts) - 1:
                # Drop the last clause/sentence from `part`.
                clauses = re.split(r"(?<=[.!?])\s+|,\s+", part)
                if len(clauses) > 1:
                    kept.append(" ".join(clauses[:-1]).strip())
            else:
                if part:
                    kept.append(part)
        s = " ".join(p for p in kept if p).strip()

    # Handle single-token / short-phrase self-corrections like "meet at 5, wait no, 6"
    # or "go to lunch, I mean dinner".
    m = SELF_CORRECTION_RE.match(s)
    if m:
        prefix, _old, replacement = m.group(1), m.group(2), m.group(3).strip()
        s = f"{prefix}{replacement}".strip()

    # Normalize spacing & punctuation.
    s = re.sub(r"\s+([,.;:!?])", r"\1", s)
    s = re.sub(r"\s{2,}", " ", s).strip()
    return s


async def is_addressed_to_agent(
    text: str,
    *,
    focused_is_text: bool = False,
    decider: Decider | None = None,
    timeout_s: float = 1.5,
) -> bool:
    """Return True if `text` is addressed to the Mac assistant, False for ambient bystander talk."""
    s = (text or "").strip()
    if not s:
        return False
    if focused_is_text:
        return True
    if IMPERATIVE_RE.search(s):
        return True
    if s.endswith("?") or QUESTION_START_RE.search(s):
        return True
    if BYSTANDER_RE.search(s):
        return False

    if decider is not None:
        # If FakeDecider has no explicit addressed_to_agent override, fall through to heuristic.
        is_unconfigured_fake = (
            getattr(decider, "name", "") == "fake"
            and isinstance(getattr(decider, "answers", None), dict)
            and "addressed_to_agent" not in decider.answers
        )
        if not is_unconfigured_fake:
            try:
                answers = await asyncio.wait_for(
                    decider.decide([dq.addressed_to_agent()], text=s),
                    timeout=timeout_s,
                )
                if answers and answers[0].probability is not None:
                    return float(answers[0].probability) >= 0.5
            except Exception:
                pass

    # Built-in fallback heuristic: ambient statements with no imperative/question
    # and not inside a focused text box are treated as bystander commentary.
    return False


MIN_COMMAND_P = 0.6  # typed prose is easy to undo; a sentence run as a command is not


async def _is_focused_command(text: str, decider: Decider | None, timeout_s: float) -> bool:
    """Command or prose? Asked only for text no rule settles. Prose when unsure."""
    name = getattr(decider, "name", "")
    if decider is None or name == "local":  # the built-in rules cannot judge this
        return False
    if name == "fake" and isinstance(getattr(decider, "answers", None), dict) and "focused_intent" not in decider.answers:
        return False
    try:
        answers = await asyncio.wait_for(decider.decide([dq.focused_intent()], text=text), timeout=timeout_s)
    except Exception:
        return False
    if not answers or answers[0].choice != "command":
        return False
    return (answers[0].probabilities or {}).get("command", 1.0) >= MIN_COMMAND_P


async def route_utterance(
    text: str,
    *,
    focused_is_text: bool = False,
    focused_role: str = "",
    app_name: str = "",
    decider: Decider | None = None,
    explicit: bool = False,
    answering: bool = False,
    fastpath: FastPath | None = None,
    has_paused_task: bool = False,
    timeout_s: float = 1.5,
) -> RouteDecision:
    """Bystander filter + 4-way intent router (`dictate | shortcut | ax_click | vision_cua`)."""
    raw = (text or "").strip()
    if not raw:
        return RouteDecision(addressed=False, mode="ignore", text="", reason="empty")

    # Before the bystander filter, which would drop "keep scrolling" or "one more".
    # It matches whole phrases only and refuses negations, so talk does not pass.
    fp = fastpath or FastPath()
    if fp.is_shortcut_like(raw, has_paused_task=has_paused_task):
        return RouteDecision(addressed=True, mode="shortcut", text=raw, reason="tier0_shortcut")

    if not explicit and not answering:
        addressed = await is_addressed_to_agent(
            raw,
            focused_is_text=focused_is_text,
            decider=decider,
            timeout_s=timeout_s,
        )
        if not addressed:
            return RouteDecision(addressed=False, mode="ignore", text=raw, reason="bystander")

    if fp.extract_click_target(raw) is not None:
        return RouteDecision(addressed=True, mode="ax_click", text=raw, reason="ax_click_target")

    if answering:
        return RouteDecision(addressed=True, mode="vision_cua", text=raw, reason="answer")

    # Explicit command verbs inside a focused text box shouldn't be dictated as literal prose.
    if focused_is_text:
        if WAKE_RE.search(raw) or FOCUSED_COMMAND_RE.search(raw):
            return RouteDecision(addressed=True, mode="vision_cua", text=raw, reason="focused_text_command")
        if await _is_focused_command(raw, decider, timeout_s):
            return RouteDecision(addressed=True, mode="vision_cua", text=raw, reason="focused_text_decider")
        cleaned = clean_dictation(raw)
        return RouteDecision(
            addressed=True,
            mode="dictate",
            text=cleaned,
            reason=f"focused_text:{focused_role or 'text'}@{app_name or 'app'}",
        )

    return RouteDecision(addressed=True, mode="vision_cua", text=raw, reason="vision_fallback")
