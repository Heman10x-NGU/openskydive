"""Decider contract: bounded, typed judgments answered by a fast backend.

Backends: OpenAI Decisions API (`openai:<model>`), structured output on any
provider (`structured:<provider spec>`), TypeSafe Jev (`jev:...`), and the
offline `local` heuristic decider in `decide/local.py`, and any server that
speaks `/v1/systemone` (`systemone:<url>`).

Adapter convention: each backend module exposes
`create(spec_rest: str, config) -> Decider`, where `spec_rest` is the decider
string after the first colon (for "structured:openrouter:x/y" it is
"openrouter:x/y").
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Literal, Protocol, Sequence, runtime_checkable

from ..types import Frame

__all__ = [
    "Question",
    "Answer",
    "Decider",
    "Frame",
    "addressed_to_agent",
    "focused_intent",
    "target",
    "step_done",
    "risk",
    "needs_replan",
]


@dataclass
class Question:
    name: str
    kind: Literal["predicate", "choice", "score"]
    instructions: str
    options: list[str] | None = None  # for choice
    levels: int | None = None  # for score (2-10)
    criteria: list[str] | None = None  # for score: what each level means, lowest first


@dataclass
class Answer:
    name: str
    kind: str
    probability: float | None = None  # predicate
    choice: str | None = None  # choice
    probabilities: dict[str, float] | None = None
    score: float | None = None  # score (0 .. levels-1; may be fractional)
    latency_ms: float = 0.0
    backend: str = ""
    confidence: float | None = None  # choice confidence when the backend reports it (Decisions API)


@runtime_checkable
class Decider(Protocol):
    name: str
    # True only when the backend looks at `images`. The brain skips the visual
    # questions (step_done, needs_replan) for the others.
    supports_images: bool = False

    async def decide(
        self,
        questions: list[Question],
        *,
        text: str = "",
        images: Sequence[Frame] = (),
        state: dict | None = None,
    ) -> list[Answer]: ...


# The standard questions. Builders keep wording in one place
# so every backend sees identical instructions.


def addressed_to_agent() -> Question:
    return Question(
        name="addressed_to_agent",
        kind="predicate",
        instructions=(
            "Is this transcript chunk a request or instruction addressed to the computer "
            "assistant (as opposed to background talk, a phone call, or the user talking "
            "to someone else)?"
        ),
    )


def focused_intent() -> Question:
    return Question(
        name="focused_intent",
        kind="choice",
        instructions=(
            "The user said this while the cursor was in a text field. Is it text to type into "
            "that field (dictate), or an instruction for the computer assistant to carry out "
            "(command)? A request to another person, such as 'please send me the report', is dictate."
        ),
        options=["dictate", "command"],
    )


def target(options: list[str]) -> Question:
    return Question(
        name="target",
        kind="choice",
        instructions=(
            "The user referred to something on screen (for example 'this' or 'that'). "
            "Which candidate element do they most likely mean?"
        ),
        options=options,
    )


def step_done() -> Question:
    return Question(
        name="step_done",
        kind="predicate",
        instructions=(
            "Looking at the latest screenshot, has the expected effect described in the "
            "text happened?"
        ),
    )


RISK_CRITERIA = [
    "Harmless: only looks or moves around, such as scrolling, opening an app or typing into a search box",
    "Minor: a small change that one step undoes, such as typing a draft or switching a view",
    "Moderate: changes content or settings and takes some effort to restore",
    "Serious: hard to undo or seen by others, such as sending a message, submitting a form or posting publicly",
    "Critical: irreversible or costly, such as deleting data, paying, changing security settings or running a "
    "system command",
]


def risk(levels: int = 5) -> Question:
    return Question(
        name="risk",
        kind="score",
        instructions=(
            "How risky is executing this computer action right now? Low = reversible, "
            "harmless (moving, scrolling, opening, typing into a search box). High = "
            "irreversible or costly (sending a message or email, deleting files or data, "
            "purchasing, submitting payment, posting publicly, changing security settings, "
            "running shell commands that modify the system)."
        ),
        levels=levels,
        criteria=list(RISK_CRITERIA) if levels == len(RISK_CRITERIA) else None,
    )


def needs_replan() -> Question:
    return Question(
        name="needs_replan",
        kind="predicate",
        instructions=(
            "Given the latest screenshot and the plan in the text, is the plan stale "
            "(the screen changed in a way that makes the remaining steps wrong, e.g. a "
            "dialog, error, login wall or a different app appeared)?"
        ),
    )
