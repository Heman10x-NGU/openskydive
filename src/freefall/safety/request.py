"""Did the user's own words ask for this Return?

"search for Naruto videos" and "send hi" already say yes to the Return that
follows the typed words. A second question would only repeat the request.
"""
from __future__ import annotations

import re
from difflib import SequenceMatcher

# Apps where Return talks to an AI. Elsewhere a message can reach a person, so it asks.
AI_CHAT_APP_RE = re.compile(r"^(?:t3 code|claude|chatgpt|codex|cursor|windsurf|gemini|perplexity|opencode)\b", re.I)
SEARCH_RE = re.compile(r"\b(?:search|look\s+up|look\s+for|find|google)\b", re.I)
SEND_RE = re.compile(r"\b(?:send|submit|ask|tell|reply|say|message|prompt)\b", re.I)
# A search that also asks for one of these is not only a search.
ACTS_RE = re.compile(
    r"\b(?:send|submit|reply|message|e-?mail|post|publish|comment|tweet|share|buy|order|pay|book|delete|remove)\b", re.I
)
REFUSED_RE = re.compile(
    r"\b(?:don['’]?t|do\s+not|never|not|without|before)\s+(?:\w+\s+){0,2}?"
    r"(?:send|sending|submit|submitting|press|pressing|hit|hitting|enter|search|searching|ask|asking)\b",
    re.I,
)
WORD_RE = re.compile(r"\w+")
SAME_WORD = 0.6  # "hi" and the misheard "high" are 0.67 alike
SHARE_SAID = 0.6  # of the typed words, how many the user said


def was_said(typed: str, request: str) -> bool:
    """True when most of the typed words are in the request, allowing for mishearing."""
    said = WORD_RE.findall(request.lower())
    words = WORD_RE.findall(typed.lower())
    known = sum(any(SequenceMatcher(None, w, s).ratio() >= SAME_WORD for s in said) for w in words)
    return bool(words) and known / len(words) >= SHARE_SAID


def asked_for_return(request: str, typed: str, app: str) -> bool:
    """True when `request` asks to search for, or to send an AI app, the words just typed."""
    if not app.strip() or not was_said(typed, request) or REFUSED_RE.search(request):
        return False
    if SEARCH_RE.search(request) and not ACTS_RE.search(request):
        return True
    return bool(SEND_RE.search(request) and AI_CHAT_APP_RE.match(app.strip()))
