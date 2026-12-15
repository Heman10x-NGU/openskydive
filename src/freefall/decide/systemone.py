"""Any server that speaks `/v1/systemone`: `opendecider serve`, SGLang with
Cloudflare Clef, or a custom checkpoint behind the same protocol.

Specs (docs/decision-models.md):
  systemone:http://127.0.0.1:8000                         text only, no key
  systemone:https://host?model=Cloudflare/clef&images=1   multimodal server
"""

from ipaddress import ip_address
from time import perf_counter
from urllib.parse import parse_qs, urlsplit

from ..providers._http import client
from .jev import wire_answers, wire_questions
from .structured import answers, validate


def is_loopback(url):
    host = urlsplit(url).hostname or ""
    if host == "localhost":
        return True
    try:
        return ip_address(host).is_loopback
    except ValueError:
        return False


class SystemOneDecider:
    def __init__(self, base_url="http://127.0.0.1:8000", *, api_key=None, model="", supports_images=False):
        parts = urlsplit(base_url)
        if parts.scheme not in ("http", "https") or not parts.hostname:
            raise ValueError("systemone needs a server URL, e.g. systemone:http://127.0.0.1:8000")
        if parts.username or parts.password:
            raise ValueError("Put the systemone key in SYSTEMONE_API_KEY, not in the URL")
        path = parts.path.rstrip("/").removesuffix("/systemone").removesuffix("/v1")
        self.base_url = f"{parts.scheme}://{parts.netloc}{path}"
        self.api_key = api_key
        self.model = model
        self.supports_images = supports_images
        self.name = f"systemone:{self.base_url}"

    async def decide(self, questions, *, text="", images=(), state=None):
        if not questions:
            return []
        validate(questions)
        start = perf_counter()
        body = {
            "state": {"text": text, "context": state or {}},
            "questions": wire_questions(questions),
        }
        if self.model:
            body["model"] = self.model
        if images and self.supports_images:
            # Data URLs: SGLang reads bare base64 as a file path.
            body["images"] = [frame.data_url() for frame in images]
        headers = {"Authorization": f"Bearer {self.api_key}"} if self.api_key else {}
        # Pooled per base URL, so a local model's few milliseconds are not
        # spent on a new connection per question.
        response = await client(self.base_url).post(
            f"{self.base_url}/v1/systemone", json=body, headers=headers, timeout=30
        )
        response.raise_for_status()
        return answers(questions, wire_answers(response.json()), self.name, start)


def create(spec_rest, config):
    url, _, query = (spec_rest or config.base_url("systemone")).partition("?")
    options = parse_qs(query)
    key = config.api_key("systemone")
    if key is None and url.startswith("https://") and not is_loopback(url):
        # The TypeSafe key belongs to a cloud account: never send it to a
        # local process or over an unencrypted connection.
        key = config.api_key("typesafe")
    return SystemOneDecider(
        url,
        api_key=key,
        model=options.get("model", [""])[0],
        supports_images=options.get("images", ["0"])[0].lower() in ("1", "true", "yes"),
    )
