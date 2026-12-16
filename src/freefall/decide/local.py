"""Offline heuristic decider. No network, instant, deliberately conservative.

Used as the fallback when no decider key is configured and inside the safety
gate when a remote decider times out.
"""
from __future__ import annotations

import re
import time
from typing import Sequence

from ..types import Frame
from .base import Answer, Question

RISKY = re.compile(
    r"\b(send|sent|sending|delete|deleting|remove|removing|erase|erasing|trash|"
    r"buy|buying|purchase|purchasing|pay|paying|payment|checkout|order|"
    r"transfer|transferring|wire|wiring|publish|publishing|post|posting|tweet|tweeting|"
    r"submit|submitting|confirm|unsubscribe|unsubscribing|uninstall|uninstalling|"
    r"format|formatting|merging|merge\s+(?:pull\s+request|pr)|(?:squash|rebase|approve)\s+and\s+merge|"
    r"merge\s+when\s+ready|auto[\s-]merge|(?:create|close)\s+pull\s+request|"
    r"sudo|rm\s+-rf|drop\s+table|reset|resetting|sign\s*out|log\s*out|empty\s+trash|permanently)\b",
    re.I,
)
MILD = re.compile(r"\b(save|download|install|accept|allow|share|invite|reply|forward|close|quit)\b", re.I)
IMPERATIVE = re.compile(
    r"\b(open|search|click|go to|find|show|type|scroll|close|play|send|write|move|start|stop|"
    r"can you|could you|please|help me|let'?s|skydive|openskydive)\b",
    re.I,
)


def risk_level(text: str, levels: int = 5) -> float:
    """0 .. levels-1; halfway for words such as "save"."""
    top = levels - 1
    if RISKY.search(text):
        return float(top)
    return top / 2 if MILD.search(text) else 0.0


class LocalDecider:
    name = "local"

    async def decide(
        self, questions: list[Question], *, text: str = "", images: Sequence[Frame] = (), state: dict | None = None
    ) -> list[Answer]:
        start = time.perf_counter()
        out = []
        for q in questions:
            a = Answer(q.name, q.kind, backend=self.name)
            if q.kind == "predicate":
                if q.name == "addressed_to_agent":
                    a.probability = 0.85 if IMPERATIVE.search(text) else 0.3
                elif q.name == "needs_replan":
                    a.probability = 0.1
                else:
                    a.probability = 0.5
            elif q.kind == "choice":
                opts = q.options or []
                words = set(re.findall(r"\w+", text.lower()))
                scores = [len(words & set(re.findall(r"\w+", o.lower()))) + 0.01 for o in opts]
                total = sum(scores) or 1.0
                a.probabilities = {o: s / total for o, s in zip(opts, scores)}
                a.choice = max(a.probabilities, key=a.probabilities.get) if opts else None
            else:
                a.score = risk_level(text, q.levels or 5)
            a.latency_ms = (time.perf_counter() - start) * 1000
            out.append(a)
        return out


def create(spec_rest: str, config) -> LocalDecider:
    return LocalDecider()
