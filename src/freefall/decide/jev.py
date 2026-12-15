"""Opt-in TypeSafe System One adapter. No network access until decide()."""

import base64
import os
from time import perf_counter
from uuid import uuid4

from ..providers._http import client
from .structured import answers, levels, validate


def wire_questions(questions):
    """Typed questions as /v1/systemone writes them."""
    items = {}
    for q in questions:
        item = {"instructions": q.instructions, "type": q.kind}
        if q.kind == "predicate":
            item["type"] = "noul"
            if q.criteria:
                item["criteria"] = dict(zip(("false", "true"), q.criteria))
        elif q.kind == "choice":
            item["criteria"] = dict(zip(q.options, q.criteria or q.options))
        else:
            item["criteria"] = levels(q)
        items[q.name] = item
    return items


def wire_answers(payload):
    """The `answers` object of a /v1/systemone reply as rows for `answers()`."""
    rows = []
    for name, row in payload["answers"].items():
        if row["type"] == "noul":
            row = {"type": "predicate", "probability": row["noul"]}
        rows.append(dict(row, name=name))
    return rows


class JevDecider:
    supports_images = True

    def __init__(
        self, model="jev-latest", *, api_key=None, base_url="https://api.typesafe.ai/v1"
    ):
        self.model = model
        self.api_key = api_key
        self.base_url = base_url.rstrip("/")
        self.name = f"typesafe:{model}"

    async def decide(self, questions, *, text="", images=(), state=None):
        if not questions:
            return []
        validate(questions)
        key = self.api_key or os.environ["TYPESAFE_API_KEY"]
        start = perf_counter()
        evidence = {"text": text, "context": state or {}}
        body = {"model": self.model, "state": evidence, "questions": wire_questions(questions)}
        if images:
            assets = {
                str(uuid4()): {
                    "type": "image",
                    "format": "jpg",
                    "data_base64": base64.b64encode(f.jpeg).decode("ascii"),
                }
                for f in images
            }
            evidence["frames"] = list(assets)
            body["assets"] = assets
        # Pooled per base URL: repeated safety questions reuse one warm TLS connection.
        response = await client(self.base_url).post(
            f"{self.base_url}/systemone",
            json=body,
            headers={"Authorization": f"Bearer {key}"},
            timeout=30,
        )
        response.raise_for_status()
        return answers(questions, wire_answers(response.json()), self.name, start)


def create(model, config):
    return JevDecider(
        "jev-latest" if model in ("", "jev") else model,  # "jev" is the family, not an API name
        api_key=config.api_key("typesafe"),
        base_url=config.base_url("typesafe") or "https://api.typesafe.ai/v1",
    )
