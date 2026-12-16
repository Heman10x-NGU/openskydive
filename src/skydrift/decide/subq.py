"""SubQ Snap, a cloud decision model that sees screenshots.

Same protocol as `systemone`, with its own key and its own picture format.
"""

import asyncio

from .systemone import SystemOneDecider

DEFAULT_MODEL = "subq-snap-1.3"
RETRY_AFTER_S = 0.2  # SubQ sends no Retry-After


def _busy(status: int) -> bool:
    return status == 429 or status >= 500


class SubQDecider(SystemOneDecider):
    def __init__(self, model=DEFAULT_MODEL, *, api_key=None, base_url="https://api.subq.ai/v1"):
        super().__init__(base_url, api_key=api_key, model=model, supports_images=True)
        self.name = f"subq:{model}"

    def wire_image(self, frame):
        return {"mediaType": "image/jpeg", "base64": frame.b64()}

    async def send(self, body):
        if not self.api_key:
            raise RuntimeError("SUBQ_API_KEY is not set")
        response = await super().send(body)
        if _busy(response.status_code):
            await asyncio.sleep(RETRY_AFTER_S)
            response = await super().send(body)
        return response


def create(model, config):
    return SubQDecider(model or DEFAULT_MODEL, api_key=config.api_key("subq"), base_url=config.base_url("subq"))
