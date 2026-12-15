"""Tier 0 local fast-path: zero-LLM shortcuts, tiling, micro-repeat, resume,
live preference rules, safe app opening, and strict exact-equality AX clicks.

Runs before Codex, Gemini, or Ollama, and is disabled whenever Gemini Live is
active so Live and Tier 0 never double-act.
"""
from __future__ import annotations

import re
import time
from dataclasses import dataclass, field
from typing import Any, Callable

from .commands import Command, validate_app_name
from .live.resolve import exact_click_command

REPEAT_WINDOW_S = 60.0  # people read for a while between scrolls

NEGATION_RE = re.compile(
    r"\b(?:don['’]?t|do\s+not|not|never|actually|cancel|wait|instead|stop)\b",
    re.I,
)

POLITE_PREFIX_RE = re.compile(
    r"^\s*(?:(?:hey\s+(?:mac|freefall|skydive|openskydive)|freefall|skydive|openskydive)\s*,?\s*)?"
    r"(?:(?:can\s+you|could\s+you|would\s+you|please)\s+)*",
    re.I,
)
POLITE_SUFFIX_RE = re.compile(r"(?:\s*,?\s*please)?\s*[.!?]*\s*$", re.I)

PREFERENCE_RE = re.compile(
    r"^\s*(?:from\s+now\s+on\s*,?\s*)?whenever\s+i\s+say\s+['\"“]?(.+?)['\"”]?\s*,?\s*"
    r"(?:please\s+)?(?:it\s+means?|mean|do|use)\s+['\"“]?(.+?)['\"”]?\s*[.!?]*\s*$",
    re.I,
)

RESUME_RE = re.compile(
    r"^(?:go\s+back\s+and\s+continue|go\s+back\s+to\s+(?:what\s+you\s+were\s+doing|that)|"
    r"resume(?:\s+(?:the\s+)?task)?|continue(?:\s+(?:the\s+)?task)?)$",
    re.I,
)

# Dropped only in front of a scroll or a repeat. In POLITE_PREFIX_RE these would
# turn dictated prose such as "just copy that" into cmd+c.
SCROLL_FILLER_RE = re.compile(r"^\s*(?:(?:hey|ok|okay|now|and|so|just)\b\s*,?\s*)+", re.I)
_SMALL = r"(?:just\s+)?(?:a\s+(?:little|tiny)\s+bit|a\s+bit|a\s+little|slightly)"
_LARGE = r"a\s+lot|way\s+(?:down|up)|far"
SCROLL_RE = re.compile(
    r"^(?P<verb>scroll|(?:keep|continue)\s+scrolling)"
    r"(?:\s+(?P<dir>down|up))?"
    rf"(?:\s+(?:(?P<small>{_SMALL})|(?P<large>{_LARGE})|some))?"
    r"(?:\s+(?P<more>more|again|further|farther))?$",
    re.I,
)

REPEAT_MORE_RE = re.compile(
    r"^(?:(a\s+little\s+bit|little\s+bit|a\s+little|a\s+bit|little|bit)\s+more|more|keep\s+going|again|one\s+more|even\s+more)$",
    re.I,
)
REPEAT_LESS_RE = re.compile(
    r"^(?:(a\s+little\s+bit|little\s+bit|a\s+little|a\s+bit|little|bit)\s+less|less|too\s+much|"
    r"back\s+(?:a\s+little\s+bit|a\s+bit|a\s+little|up))$",
    re.I,
)

OPEN_APP_RE = re.compile(
    r"^(?:open|launch|switch\s+to|focus\s+app)\s+(.+?)(?:\s+app)?$",
    re.I,
)
CLICK_TARGET_RE = re.compile(
    r"^(?:click|press|tap|focus)(?:\s+on)?\s+(?:the\s+)?(.+)$",
    re.I,
)
ROLE_SUFFIX_RE = re.compile(
    r"\s+(?:button|link|tab|field|box|checkbox|item|menu)$",
    re.I,
)
URL_OR_SENTENCE_RE = re.compile(
    r"(?:\.(?:com|org|net|io|ai|dev|gov|edu|co|app)\b|^www\.|\b(?:and|then|for|with|from|into|that|this|my|your)\b)",
    re.I,
)
OPEN_DETERMINER_RE = re.compile(r"^(?:a|an|the|my|this|that|some)\s+", re.I)

STATIC_SHORTCUTS: list[tuple[re.Pattern[str], list[str]]] = [
    (re.compile(r"^(?:open\s+(?:a\s+)?)?new\s+tab$", re.I), ["cmd", "t"]),
    (re.compile(r"^close\s+(?:this\s+|the\s+)?tab$", re.I), ["cmd", "w"]),
    (
        re.compile(r"^(?:reopen(?:\s+(?:the\s+)?(?:last\s+|closed\s+)?tab)?|bring\s+(?:it|that)\s+back|bring\s+back\s+(?:the\s+)?tab)$", re.I),
        ["cmd", "shift", "t"],
    ),
    (re.compile(r"^go\s+back$", re.I), ["cmd", "["]),
    (re.compile(r"^go\s+forward$", re.I), ["cmd", "]"]),
    (re.compile(r"^(?:open\s+)?find(?:\s+(?:on|in)\s+(?:the\s+)?page)?$", re.I), ["cmd", "f"]),
    (re.compile(r"^copy(?:\s+(?:that|this|it))?$", re.I), ["cmd", "c"]),
    (re.compile(r"^undo(?:\s+(?:that|it))?$", re.I), ["cmd", "z"]),
    (re.compile(r"^(?:reload|refresh)(?:\s+(?:the\s+)?page)?$", re.I), ["cmd", "r"]),
]

ZOOM_IN_RE = re.compile(
    r"^(?:zoom\s+in|(?:make\s+(?:the\s+)?)?(?:font|text)\s+bigger|bigger\s+(?:font|text)|increase\s+(?:font|text)(?:\s+size)?)$",
    re.I,
)
ZOOM_OUT_RE = re.compile(
    r"^(?:zoom\s+out|(?:make\s+(?:the\s+)?)?(?:font|text)\s+smaller|smaller\s+(?:font|text)|decrease\s+(?:font|text)(?:\s+size)?)$",
    re.I,
)

TILE_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"^(?:(?:snap|tile|move|put)\s+(?:to\s+|on\s+)?(?:the\s+)?)?left\s+half$|^tile\s+left$|^snap\s+left$", re.I), "left"),
    (re.compile(r"^(?:(?:snap|tile|move|put)\s+(?:to\s+|on\s+)?(?:the\s+)?)?right\s+half$|^tile\s+right$|^snap\s+right$", re.I), "right"),
    (re.compile(r"^(?:maximize(?:\s+(?:this\s+|the\s+)?window)?|tile\s+max)$", re.I), "max"),
    (
        re.compile(
            r"^(?:move\s+(?:(?:this\s+|the\s+)?window\s+)?to\s+(?:this|the\s+main|main|primary)\s+screen|tile\s+main)$",
            re.I,
        ),
        "main",
    ),
]


@dataclass
class FastPathResult:
    kind: str  # "command" | "resume" | "preference"
    commands: list[Command] = field(default_factory=list)
    meta: dict[str, Any] = field(default_factory=dict)


def strip_utterance(text: str) -> str:
    s = POLITE_PREFIX_RE.sub("", text.strip())
    s = POLITE_SUFFIX_RE.sub("", s)
    return " ".join(s.split())


def scroll_text(norm: str) -> str:
    """`norm` without leading fillers. For scroll and repeat matching only."""
    return strip_utterance(SCROLL_FILLER_RE.sub("", norm))


def parse_scroll(norm: str) -> tuple[str, int] | None:
    """(direction or "", pixels) for a spoken scroll. A bare "scroll" is None."""
    m = SCROLL_RE.match(scroll_text(norm))
    if not m:
        return None
    large = (m["large"] or "").lower()
    direction = (m["dir"] or "").lower()
    if not direction and large.startswith("way"):
        direction = large.split()[-1]  # "scroll way up"
    if not (direction or m["more"] or m["verb"].lower() != "scroll"):
        return None
    return direction, 160 if m["small"] else 720 if large else 360


def _press_cmd(keys: list[str], *, app: str = "") -> Command:
    return Command("press", {"keys": list(keys)}, raw=f"press {'+'.join(keys)}", app=app)


def _scroll_cmd(x: int, y: int, dy: int, *, app: str = "") -> Command:
    return Command(
        "scroll", {"x": x, "y": y, "dx": 0, "dy": dy}, raw=f"scroll {x} {y} 0 {dy}", app=app, anchor="window"
    )


class FastPath:
    """Stateful Tier 0 local fast-path for one session."""

    def __init__(self, *, clock: Callable[[], float] | None = None):
        self._clock = clock or time.monotonic
        # (monotonic_ts, kind: "scroll"|"zoom"|"font", params: dict)
        self.last_repeatable: tuple[float, str, dict[str, Any]] | None = None
        # normalized trigger -> meaning
        self.preferences: dict[str, str] = {}

    def has_negation(self, text: str) -> bool:
        return bool(NEGATION_RE.search(text or ""))

    def is_preference(self, text: str) -> bool:
        return bool(PREFERENCE_RE.match((text or "").strip()))

    def is_resume(self, text: str) -> bool:
        norm = strip_utterance(text or "")
        return bool(RESUME_RE.match(norm))

    def apply_preferences(self, text: str) -> str:
        """Apply live session preference rules without rewriting a rule definition itself."""
        if not self.preferences or self.is_preference(text):
            return text
        out = text
        for trigger, meaning in self.preferences.items():
            pattern = re.compile(rf"(?<!\w){re.escape(trigger)}(?!\w)", re.I)
            out = pattern.sub(meaning, out)
        return out

    def preference_instructions(self) -> list[str]:
        return [
            f"User preference: whenever the user says {trigger!r}, mean {meaning!r}."
            for trigger, meaning in self.preferences.items()
        ]

    def extract_click_target(self, text: str) -> str | None:
        if not text or self.has_negation(text):
            return None
        norm = strip_utterance(text)
        m = CLICK_TARGET_RE.match(norm)
        if not m:
            return None
        target = m.group(1).strip().strip("\"'“”")
        return target or None

    def is_shortcut_like(self, text: str, *, has_paused_task: bool = False) -> bool:
        """True if `text` matches any non-AX Tier 0 pattern (without mutating state)."""
        if not text or self.has_negation(text):
            return False
        if self.is_preference(text):
            return True
        norm = strip_utterance(text)
        if not norm:
            return False
        if has_paused_task and RESUME_RE.match(norm):
            return True
        if self._has_active_repeatable():
            repeat = scroll_text(norm)
            if REPEAT_MORE_RE.match(repeat) or REPEAT_LESS_RE.match(repeat):
                return True
        if parse_scroll(norm) is not None or ZOOM_IN_RE.match(norm) or ZOOM_OUT_RE.match(norm):
            return True
        if any(p.match(norm) for p, _ in STATIC_SHORTCUTS):
            return True
        if any(p.match(norm) for p, _ in TILE_PATTERNS):
            return True
        if self._parse_open_app(norm) is not None:
            return True
        return False

    def _has_active_repeatable(self) -> bool:
        if self.last_repeatable is None:
            return False
        ts, _, _ = self.last_repeatable
        return (self._clock() - ts) <= REPEAT_WINDOW_S

    def _last_scroll_direction(self) -> str:
        if self._has_active_repeatable():
            _, kind, params = self.last_repeatable  # type: ignore[misc]
            if kind == "scroll" and int(params["dy"]) < 0:
                return "up"
        return "down"

    def _parse_open_app(self, norm: str) -> str | None:
        m = OPEN_APP_RE.match(norm)
        if not m:
            return None
        candidate = m.group(1).strip().strip("\"'“”")
        if not candidate or OPEN_DETERMINER_RE.match(candidate):
            return None
        if URL_OR_SENTENCE_RE.search(candidate):
            return None
        if len(candidate.split()) > 4:
            return None
        return validate_app_name(candidate)

    def match(
        self,
        text: str,
        *,
        app: str = "",
        center: tuple[int, int] = (640, 400),
        live_active: bool = False,
        has_paused_task: bool = False,
    ) -> FastPathResult | None:
        """Match non-AX Tier 0 intents (shortcuts, tiling, micro-repeat, resume,
        live preference rule, and safe `open_app`)."""
        if live_active or not text or not text.strip():
            return None
        if self.has_negation(text):
            return None

        # 1. Live preference rule: "whenever I say X, mean Y"
        m_pref = PREFERENCE_RE.match(text.strip())
        if m_pref:
            trigger = " ".join(m_pref.group(1).strip().lower().split())
            meaning = " ".join(m_pref.group(2).strip().split())
            if trigger and meaning:
                self.preferences[trigger] = meaning
                return FastPathResult(
                    kind="preference",
                    meta={
                        "trigger": trigger,
                        "meaning": meaning,
                        "instruction": f"User preference: whenever the user says {trigger!r}, mean {meaning!r}.",
                    },
                )
            return None

        norm = strip_utterance(text)
        if not norm:
            return None

        # 2. 1-slot task resume (only when a paused task actually exists)
        if has_paused_task and RESUME_RE.match(norm):
            return FastPathResult(kind="resume")

        now = self._clock()
        cx, cy = center

        # 3. Micro-repeat steering (60 s memory)
        if self._has_active_repeatable():
            _, rkind, rparams = self.last_repeatable  # type: ignore[misc]
            repeat = scroll_text(norm)
            m_more = REPEAT_MORE_RE.match(repeat)
            m_less = REPEAT_LESS_RE.match(repeat)
            if m_more or m_less:
                reverse = bool(m_less)
                small = bool((m_more and m_more.group(1)) or (m_less and m_less.group(1)))
                if rkind == "scroll":
                    base_dy = int(rparams["dy"])
                    sign = -1 if base_dy < 0 else 1
                    if reverse:
                        sign = -sign
                    mag = 160 if small else abs(base_dy)
                    dy = sign * mag
                    self.last_repeatable = (now, "scroll", {"dy": dy})
                    return FastPathResult(
                        kind="command",
                        commands=[_scroll_cmd(cx, cy, dy, app=app)],
                        meta={"rule": "micro_repeat", "action": "scroll", "reverse": reverse},
                    )
                if rkind in {"zoom", "font"}:
                    direction = int(rparams["dir"])
                    if reverse:
                        direction = -direction
                    keys = ["cmd", "="] if direction > 0 else ["cmd", "-"]
                    self.last_repeatable = (now, rkind, {"dir": direction})
                    return FastPathResult(
                        kind="command",
                        commands=[_press_cmd(keys, app=app)],
                        meta={"rule": "micro_repeat", "action": rkind, "reverse": reverse},
                    )

        # 4. Scroll shortcut
        scroll = parse_scroll(norm)
        if scroll is not None:
            direction, amount = scroll
            direction = direction or self._last_scroll_direction()
            dy = amount if direction == "down" else -amount
            self.last_repeatable = (now, "scroll", {"dy": dy})
            return FastPathResult(
                kind="command",
                commands=[_scroll_cmd(cx, cy, dy, app=app)],
                meta={"rule": "shortcut", "action": f"scroll_{direction}"},
            )

        # 5. Zoom / font size shortcuts
        if ZOOM_IN_RE.match(norm):
            rkind = "zoom" if "zoom" in norm.lower() else "font"
            self.last_repeatable = (now, rkind, {"dir": 1})
            return FastPathResult(
                kind="command",
                commands=[_press_cmd(["cmd", "="], app=app)],
                meta={"rule": "shortcut", "action": f"{rkind}_in"},
            )
        if ZOOM_OUT_RE.match(norm):
            rkind = "zoom" if "zoom" in norm.lower() else "font"
            self.last_repeatable = (now, rkind, {"dir": -1})
            return FastPathResult(
                kind="command",
                commands=[_press_cmd(["cmd", "-"], app=app)],
                meta={"rule": "shortcut", "action": f"{rkind}_out"},
            )

        # 6. Static essential shortcuts
        for pattern, keys in STATIC_SHORTCUTS:
            if pattern.match(norm):
                return FastPathResult(
                    kind="command",
                    commands=[_press_cmd(keys, app=app)],
                    meta={"rule": "shortcut", "keys": keys},
                )

        # 7. Window tiling
        for pattern, pos in TILE_PATTERNS:
            if pattern.match(norm):
                return FastPathResult(
                    kind="command",
                    commands=[Command("tile", {"position": pos}, raw=f"tile {pos}", app=app)],
                    meta={"rule": "tile", "position": pos},
                )

        # 8. Safe open_app
        app_name = self._parse_open_app(norm)
        if app_name is not None:
            return FastPathResult(
                kind="command",
                commands=[Command("open_app", {"app": app_name}, raw=f'open_app "{app_name}"', app=app_name)],
                meta={"rule": "open_app", "app": app_name},
            )

        return None

    def match_click(
        self,
        text: str,
        ax_result: dict[str, Any] | list[dict[str, Any]] | None,
        *,
        app: str = "",
        live_active: bool = False,
    ) -> FastPathResult | None:
        """Strict `match_exact` direct voice -> AX click (Tier 0)."""
        if live_active or ax_result is None or not text or self.has_negation(text):
            return None
        target = self.extract_click_target(text)
        if not target:
            return None
        cmd = exact_click_command(target, ax_result, app=app)
        if cmd is None:
            stripped = ROLE_SUFFIX_RE.sub("", target).strip()
            if stripped and stripped != target:
                cmd = exact_click_command(stripped, ax_result, app=app)
        if cmd is None:
            return None
        return FastPathResult(
            kind="command",
            commands=[cmd],
            meta={"rule": "ax_exact", "target_label": cmd.target_label, "role": cmd.role},
        )
