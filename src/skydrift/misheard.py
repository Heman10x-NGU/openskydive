"""Names the voice model writes wrong, put right before anything acts on them.

arXiv is said like "archive", so "open arxiv.org" arrives as "open archive.org".
The Internet Archive is meant only when the user names it.
"""
from __future__ import annotations

import re

_INTERNET_ARCHIVE_RE = re.compile(r"\b(?:internet\s+archive|wayback)\b", re.IGNORECASE)
# Not inside a longer address: web.archive.org and archive.org/details/... stay.
_ARXIV_SITE_RE = re.compile(
    r"(?<![\w./@-])(?:archives?|archiv|ar\s?x?ive?|r\s?ziv|r\s?cube|oxiv|azov)(?:\.|\s+dot\s+)org\b(?!/)", re.IGNORECASE
)
_EXCALIDRAW_RE = re.compile(r"\b(?:ex\s?cali?br?a|excalib|ex\s?cali\s+draw|x\s+calidraw)\b", re.IGNORECASE)
# Also a sword in a story, so only where a site can stand.
_EXCALIBUR_RE = re.compile(r"\b((?:open|in|into|on|onto|clear|use)\s+(?:up\s+)?)excalibur\b", re.IGNORECASE)


_TYPED_RE = re.compile(r"^\s*(?:please\s+)?(?:type|dictate)\b", re.IGNORECASE)


def fix_names(text: str) -> str:
    if not _INTERNET_ARCHIVE_RE.search(text) and not _TYPED_RE.match(text):
        text = _ARXIV_SITE_RE.sub("arxiv.org", text)
    return _EXCALIBUR_RE.sub(r"\1Excalidraw", _EXCALIDRAW_RE.sub("Excalidraw", text))
