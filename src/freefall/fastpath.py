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
from urllib.parse import quote_plus, urlsplit

from .commands import Command, validate_app_name, validate_url
from .live.resolve import exact_click_command
from .safety.request import spoken_return

REPEAT_WINDOW_S = 60.0  # people read for a while between scrolls
CUSTOM_WORDS_MAX = 50
CUSTOM_WORD_MAX_LEN = 80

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
    r"^(?:open|launch|switch\s+to|focus\s+app)\s+(.+?)$",
    re.I,
)
APP_SUFFIX_RE = re.compile(r"\s+(?:app|browser|application)$", re.I)
NAV_LEADIN_RE = re.compile(r"^\s*(?:(?:first|now|then|okay|ok|hey|so)\b\s*,?\s*)+", re.I)
CLICK_TARGET_RE = re.compile(
    r"^(?:click|press|tap|focus)(?:\s+on)?\s+(?:the\s+)?(.+)$",
    re.I,
)
ROLE_SUFFIX_RE = re.compile(
    r"\s+(?:button|link|tab|field|box|checkbox|item|menu)$",
    re.I,
)
URL_OR_SENTENCE_RE = re.compile(
    r"(?:^[a-z][a-z0-9+.-]*:|\.(?:com|org|net|io|ai|dev|gov|edu|co|app|gg|tv|xyz|me)\b|^www\.|"
    r"\b(?:and|then|for|with|from|into|that|this|my|your)\b)",
    re.I,
)
OPEN_DETERMINER_RE = re.compile(r"^(?:a|an|the|my|this|that|some)(?:\s+|$)", re.I)
APP_CONNECTOR_RE = re.compile(r"\b(?:in|on|of|to|a|an|the)\b", re.I)

VALID_TLDS = frozenset({
    "com", "org", "net", "io", "ai", "dev", "app", "co", "edu", "gov", "gg", "tv", "xyz", "me",
})
BROWSER_ALIASES: dict[str, str] = {
    "chrome": "Google Chrome",
    "google chrome": "Google Chrome",
    "dia": "Dia",
    "diya": "Dia",
    "deya": "Dia",
    "the uh": "Dia",
    "safari": "Safari",
    "arc": "Arc",
    "firefox": "Firefox",
    "brave": "Brave Browser",
    "brave browser": "Brave Browser",
    "edge": "Microsoft Edge",
    "microsoft edge": "Microsoft Edge",
    "opera": "Opera",
    "vivaldi": "Vivaldi",
    "zen": "Zen Browser",
    "zen browser": "Zen Browser",
    "comet": "Comet",
    "orion": "Orion",
    "chromium": "Chromium",
}
APP_ALIASES: dict[str, str] = {
    **BROWSER_ALIASES,
    "the uh browser": "Dia",
    "t3": "T3 Code (Beta)",
    "t3 code": "T3 Code (Beta)",
    "t three": "T3 Code (Beta)",
    "t three code": "T3 Code (Beta)",
    "vscode": "Visual Studio Code",
    "vs code": "Visual Studio Code",
}

WELL_KNOWN_SITES: dict[str, str] = {
    "github": "https://github.com",
    "my github": "https://github.com",
    "youtube": "https://www.youtube.com",
}

IN_BROWSER_RE = re.compile(r"^(?P<head>.+?)\s+(?:in|on|using)\s+(?P<browser>.+)$", re.I)
OPEN_URL_VERB_RE = re.compile(
    r"^(?:open|go\s+to|navigate\s+to|visit|browse\s+to|launch)\s+(?P<target>.+)$",
    re.I,
)
# How people ask for a site. Used for sites only: the rest must be a known site
# or a real domain, so "pull up a chair" and "just open it" stay what they are.
SITE_LEADIN_RE = re.compile(r"^\s*(?:(?:just|uh+|um+|yeah|yes)\b\s*,?\s*)+", re.I)
SITE_VERB_RE = re.compile(r"^(?:(?:open|pull|bring)\s+up|take\s+me\s+to)\s+", re.I)
SITE_TAIL_RE = re.compile(r"(?:\s+(?:for\s+me|in\s+(?:a\s+)?new\s+tab|in\s+(?:my|the)\s+browser))+$", re.I)
SITE_NOUN_RE = re.compile(r"^(?:the|my)\s+|\s+(?:website|site|homepage)$", re.I)
# Without "me" and "app", which are words: "open settings dot app".
SPOKEN_DOT_RE = re.compile(rf"\s+dot\s+({'|'.join(sorted(VALID_TLDS - {'me', 'app'}))})\b", re.I)
_MID_BROWSER = r"(?:\s+(?:in|on|using)\s+(?P<mid_browser>[^,.;]+?))?"
YOUTUBE_SEARCH_RE = re.compile(
    r"^(?:"
    rf"(?:open|go\s+to|navigate\s+to|visit|launch)\s+(?:https?://)?(?:www\.)?youtube(?:\.com)?{_MID_BROWSER}(?:\s*[,.;]?\s*(?:and|then))+\s+search(?:\s+(?:on\s+)?youtube)?\s+(?:for\s+)?|"
    r"search(?:\s+on)?\s+youtube(?:\.com)?\s+(?:for\s+)?|"
    r"youtube\s+search(?:\s+for)?\s+"
    r")(?P<query>.+)$",
    re.I,
)
GOOGLE_SEARCH_RE = re.compile(
    r"^(?:"
    rf"(?:open|go\s+to|navigate\s+to|visit|launch)\s+(?:https?://)?(?:www\.)?google(?:\.com)?{_MID_BROWSER}(?:\s*[,.;]?\s*(?:and|then))+\s+search(?:\s+(?:on\s+)?google)?\s+(?:for\s+)?|"
    r"search(?:\s+on)?\s+(?:google(?:\.com)?|the\s+web|online)\s+(?:for\s+)?|"
    r"google\s+search(?:\s+for)?\s+"
    r")(?P<query>.+)$",
    re.I,
)
GITHUB_SEARCH_RE = re.compile(
    r"^(?:"
    rf"(?:open|go\s+to|navigate\s+to|visit|launch)\s+(?:https?://)?(?:www\.)?github(?:\.com)?{_MID_BROWSER}(?:\s*[,.;]?\s*(?:and|then))+\s+search(?:\s+(?:on\s+)?github)?\s+(?:for\s+)?|"
    r"search(?:\s+on)?\s+github(?:\.com)?\s+(?:for\s+)?"
    r")(?P<query>.+)$",
    re.I,
)
SEARCH_FOLLOWUP_RE = re.compile(
    r"\b(?:and|then)\s+(?:click|open|play|select|press|scroll|type|download|copy|comment|subscribe)\b",
    re.I,
)
EXPLICIT_SCHEME_RE = re.compile(r"^([a-z][a-z0-9+.-]*):", re.I)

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
        # user custom vocabulary: spoken phrase -> replacement
        self.custom_words: dict[str, str] = {}
        self._custom_words_cache: tuple[tuple[tuple[str, str], ...], re.Pattern[str] | None, dict[str, str]] | None = None

    def set_custom_words(self, words: dict[str, str]) -> dict[str, str]:
        """Store sanitized custom vocabulary replacements (max 50 entries, non-empty keys <= 80 chars, values <= 80 chars)."""
        cleaned: dict[str, str] = {}
        for raw_k, raw_v in words.items():
            if not isinstance(raw_k, str) or not isinstance(raw_v, str):
                continue
            k = raw_k.strip()
            v = raw_v.strip()
            if not k or len(k) > CUSTOM_WORD_MAX_LEN or len(v) > CUSTOM_WORD_MAX_LEN:
                continue
            cleaned[k] = v
            if len(cleaned) >= CUSTOM_WORDS_MAX:
                break
        self.custom_words = cleaned
        self._custom_words_cache = None
        return dict(cleaned)

    def apply_custom_words(self, text: str) -> str:
        """Apply custom word replacements (longest-key-first, case-insensitive, word-boundary safe)."""
        if not text or not self.custom_words:
            return text
        items = tuple(self.custom_words.items())
        if self._custom_words_cache is None or self._custom_words_cache[0] != items:
            lookup: dict[str, str] = {}
            for raw_k, raw_v in items:
                if not isinstance(raw_k, str) or not isinstance(raw_v, str):
                    continue
                k = raw_k.strip()
                v = raw_v.strip()
                if not k or len(k) > CUSTOM_WORD_MAX_LEN or len(v) > CUSTOM_WORD_MAX_LEN:
                    continue
                lookup[k.lower()] = v
                if len(lookup) >= CUSTOM_WORDS_MAX:
                    break
            if not lookup:
                self._custom_words_cache = (items, None, {})
                return text
            alts = "|".join(re.escape(k) for k in sorted(lookup, key=len, reverse=True))
            pattern = re.compile(rf"(?<!\w)(?:{alts})(?!\w)", re.I)
            self._custom_words_cache = (items, pattern, lookup)
        _, pattern, lookup = self._custom_words_cache
        if pattern is None:
            return text
        return pattern.sub(lambda m: lookup[m.group(0).lower()], text)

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

    def is_shortcut_like(self, text: str, *, has_paused_task: bool = False, app: str = "") -> bool:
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
        if spoken_return(norm, app):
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
        if self._parse_open_url(norm) is not None:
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

    def _strip_nav_leadin(self, norm: str) -> str:
        s = norm
        while True:
            nxt = strip_utterance(NAV_LEADIN_RE.sub("", s))
            if nxt == s:
                return s
            s = nxt

    def _norm_alias(self, text: str) -> str:
        return " ".join(re.sub(r",+", " ", text.strip().strip("\"'“”")).lower().split())

    def _resolve_browser_alias(self, text: str) -> str | None:
        raw = self._norm_alias(text)
        if not raw:
            return None
        if raw in BROWSER_ALIASES:
            return BROWSER_ALIASES[raw]
        stripped = APP_SUFFIX_RE.sub("", raw).strip()
        if stripped in BROWSER_ALIASES:
            return BROWSER_ALIASES[stripped]
        if stripped.startswith("the "):
            inner = stripped[4:].strip()
            if inner in BROWSER_ALIASES:
                return BROWSER_ALIASES[inner]
        return None

    def _extract_browser_suffix(self, text: str) -> tuple[str, str | None]:
        m = IN_BROWSER_RE.match(text)
        if not m:
            return text, None
        browser = self._resolve_browser_alias(m.group("browser"))
        if browser is None:
            return text, None
        return m.group("head").strip(), browser

    def _parse_open_url(self, norm: str) -> tuple[str, str | None] | None:
        s = self._strip_nav_leadin(SITE_LEADIN_RE.sub("", self._strip_nav_leadin(norm)))
        s = SITE_VERB_RE.sub("open ", s)
        if not s:
            return None
        head, browser = self._extract_browser_suffix(s)

        # 1. Direct web-search URLs (YouTube, Google/web, GitHub)
        for pattern, template in (
            (YOUTUBE_SEARCH_RE, "https://www.youtube.com/results?search_query={}"),
            (GOOGLE_SEARCH_RE, "https://www.google.com/search?q={}"),
            (GITHUB_SEARCH_RE, "https://github.com/search?q={}"),
        ):
            m = pattern.match(head)
            if m:
                mid_browser = m.groupdict().get("mid_browser")
                resolved_browser = browser
                if mid_browser:
                    resolved_mid = self._resolve_browser_alias(mid_browser)
                    if resolved_mid is None:
                        continue
                    resolved_browser = resolved_browser or resolved_mid
                query = m.group("query").strip().strip("\"'“”")
                if not query or SEARCH_FOLLOWUP_RE.search(query):
                    return None
                url = validate_url(template.format(quote_plus(query)))
                return (url, resolved_browser) if url is not None else None

        # 2. Direct URL / domain navigation (and generic well-known sites)
        if browser is None:
            head, browser = self._extract_browser_suffix(SITE_TAIL_RE.sub("", s))
        m = OPEN_URL_VERB_RE.match(SITE_TAIL_RE.sub("", head))
        if not m:
            return None
        target = SITE_NOUN_RE.sub("", m.group("target").strip().strip("\"'“”"))
        target = re.sub(r"^you\s+tube\b", "youtube", SPOKEN_DOT_RE.sub(r".\1", target), flags=re.I)
        if not target:
            return None
        low_target = " ".join(target.lower().split())
        if low_target in WELL_KNOWN_SITES:
            return WELL_KNOWN_SITES[low_target], browser
        if any(ch.isspace() for ch in target):
            return None

        m_scheme = EXPLICIT_SCHEME_RE.match(target)
        if m_scheme:
            if m_scheme.group(1).lower() not in {"http", "https"}:
                return None
            url = validate_url(target)
            return (url, browser) if url is not None else None

        if target.lower().startswith("www."):
            url = validate_url("https://" + target)
            return (url, browser) if url is not None else None

        # Bare domain with optional :port and /path?query#fragment: require a real TLD
        # so prose like "version 2.0" or "dr. smith" is never treated as a URL.
        candidate = "https://" + target
        url = validate_url(candidate)
        if url is None:
            return None
        host = (urlsplit(url).hostname or "").lower()
        if "." not in host:
            return None
        tld = host.rsplit(".", 1)[-1]
        if tld not in VALID_TLDS:
            return None
        return url, browser

    def _parse_open_app(self, norm: str) -> str | None:
        s = self._strip_nav_leadin(norm)
        m = OPEN_APP_RE.match(s)
        if not m:
            return None
        raw_candidate = m.group(1).strip().strip("\"'“”")
        if not raw_candidate:
            return None
        low_raw = self._norm_alias(raw_candidate)
        if low_raw in APP_ALIASES:
            return APP_ALIASES[low_raw]

        had_suffix = bool(APP_SUFFIX_RE.search(raw_candidate))
        candidate = APP_SUFFIX_RE.sub("", raw_candidate).strip()
        if not candidate:
            return None
        low_cand = self._norm_alias(candidate)
        if low_cand in APP_ALIASES:
            return APP_ALIASES[low_cand]

        if had_suffix and re.match(r"^the\s+", candidate, re.I):
            candidate = re.sub(r"^the\s+", "", candidate, count=1, flags=re.I).strip()
            if not candidate:
                return None
            low_cand = self._norm_alias(candidate)
            if low_cand in APP_ALIASES:
                return APP_ALIASES[low_cand]
            if APP_CONNECTOR_RE.search(candidate):
                return None

        if OPEN_DETERMINER_RE.match(candidate):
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

        if spoken_return(norm, app):
            return FastPathResult(kind="command", commands=[_press_cmd(["return"], app=app)], meta={"rule": "shortcut", "keys": ["return"]})

        # 7. Window tiling
        for pattern, pos in TILE_PATTERNS:
            if pattern.match(norm):
                return FastPathResult(
                    kind="command",
                    commands=[Command("tile", {"position": pos}, raw=f"tile {pos}", app=app)],
                    meta={"rule": "tile", "position": pos},
                )

        # 8. Instant Tier 0 URL & web search (`open_url`)
        parsed_url = self._parse_open_url(norm)
        if parsed_url is not None:
            url, browser = parsed_url
            args_url: dict[str, Any] = {"url": url}
            if browser:
                args_url["app"] = browser
            raw_url_cmd = f'open_url "{url}"' + (f' "{browser}"' if browser else "")
            return FastPathResult(
                kind="command",
                commands=[Command("open_url", args_url, raw=raw_url_cmd, app=browser or "")],
                meta={"rule": "open_url", "url": url, **({"app": browser} if browser else {})},
            )

        # 9. Safe open_app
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
