"""Telegram delivery for SOS messages (temporary channel, needs some internet).

Two ways to reach Telegram, same message either way:

* direct  - this process holds the bot token and calls api.telegram.org
            (used by `safetrip serve` as a relay for the phone, and by the
            `safetrip telegram-test` command);
* relay   - POST {text, details, lat, lon, accuracy_m} to a relay URL that
            holds the token (the Cloudflare Worker in relay/, or another
            `safetrip serve`). The phone app uses this so the bot token is
            not baked into the APK.

Configuration comes from environment variables, never from source code:

    SAFETRIP_TG_TOKEN    bot token from @BotFather
    SAFETRIP_TG_CHAT     chat id of the rescue/organiser group (e.g. -1001234567890)
    SAFETRIP_TG_RELAY    optional relay URL (instead of token + chat)
    SAFETRIP_TG_SECRET   optional shared secret, sent as X-SafeTrip-Secret

Bot API methods used (https://core.telegram.org/bots/api):
    sendMessage  chat_id, text (1-4096 chars)
    sendLocation chat_id, latitude, longitude, horizontal_accuracy (0-1500 m)
    getUpdates   (only by `safetrip telegram-chat-id`, to find the chat id)

Only the standard library is used (urllib).
"""
from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Callable

API = "https://api.telegram.org"
TIMEOUT_S = 15
MAX_TEXT = 4096
MAX_ACCURACY_M = 1500

Opener = Callable[..., object]  # urllib.request.urlopen-compatible (injectable for tests)


@dataclass
class TelegramConfig:
    token: str | None = None
    chat_id: str | None = None
    relay_url: str | None = None
    secret: str | None = None

    @classmethod
    def from_env(cls, env: dict | None = None) -> "TelegramConfig":
        e = os.environ if env is None else env
        return cls(token=e.get("SAFETRIP_TG_TOKEN") or None, chat_id=e.get("SAFETRIP_TG_CHAT") or None,
                   relay_url=e.get("SAFETRIP_TG_RELAY") or None, secret=e.get("SAFETRIP_TG_SECRET") or None)

    @property
    def mode(self) -> str | None:
        if self.relay_url:
            return "relay"
        if self.token and self.chat_id:
            return "direct"
        return None

    def missing(self) -> list[str]:
        if self.mode:
            return []
        return ["SAFETRIP_TG_TOKEN + SAFETRIP_TG_CHAT, or SAFETRIP_TG_RELAY"]


class TelegramError(RuntimeError):
    pass


# --------------------------------------------------------------------- message
def full_text(text: str, details: dict | None = None) -> str:
    """The 160-char SOS line first (identical to the SMS), then optional detail lines."""
    lines = [text.strip()]
    for key, val in (details or {}).items():
        if val not in (None, "", []):
            lines.append(f"{key}: {val}")
    out = "\n".join(lines)
    return out[:MAX_TEXT]


def _valid_coords(lat, lon) -> bool:
    try:
        return -90 <= float(lat) <= 90 and -180 <= float(lon) <= 180
    except (TypeError, ValueError):
        return False


# ------------------------------------------------------------------ transport
def _post_json(url: str, payload: dict, opener: Opener, headers: dict | None = None) -> dict:
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(url, data=data, method="POST",
                                 headers={"Content-Type": "application/json", **(headers or {})})
    try:
        with opener(req, timeout=TIMEOUT_S) as resp:  # type: ignore[attr-defined]
            body = resp.read()
    except urllib.error.HTTPError as exc:  # Telegram returns JSON error bodies with 4xx
        body = exc.read()
    except (urllib.error.URLError, OSError) as exc:
        raise TelegramError(f"no connection: {exc}") from exc
    try:
        return json.loads(body.decode("utf-8") or "{}")
    except json.JSONDecodeError as exc:
        raise TelegramError(f"unexpected reply: {body[:200]!r}") from exc


def _bot_call(cfg: TelegramConfig, method: str, payload: dict, opener: Opener) -> dict:
    r = _post_json(f"{API}/bot{cfg.token}/{method}", payload, opener)
    if not r.get("ok"):
        raise TelegramError(f"{method} failed: {r.get('description') or r}")
    return r["result"]


def send_sos(cfg: TelegramConfig, text: str, *, details: dict | None = None, lat=None, lon=None,
             accuracy_m=None, opener: Opener = urllib.request.urlopen) -> dict:
    """Deliver one SOS. Returns {"ok": True, "mode", "message_id", "location_sent"}.

    Raises TelegramError when nothing was delivered; the caller keeps the SOS
    in the 'prepared' state and retries later.
    """
    if not text or not text.strip():
        raise TelegramError("empty SOS text")
    mode = cfg.mode
    if mode is None:
        raise TelegramError("Telegram is not configured: " + "; ".join(cfg.missing()))

    if mode == "relay":
        payload = {"text": text, "details": details or {}, "lat": lat, "lon": lon, "accuracy_m": accuracy_m}
        headers = {"X-SafeTrip-Secret": cfg.secret} if cfg.secret else {}
        r = _post_json(cfg.relay_url, payload, opener, headers)  # type: ignore[arg-type]
        if not r.get("ok"):
            raise TelegramError(f"relay refused: {r.get('error') or r}")
        return {"ok": True, "mode": "relay", "message_id": r.get("message_id"),
                "location_sent": bool(r.get("location_sent"))}

    msg = _bot_call(cfg, "sendMessage", {"chat_id": cfg.chat_id, "text": full_text(text, details)}, opener)
    location_sent = False
    if _valid_coords(lat, lon):
        loc = {"chat_id": cfg.chat_id, "latitude": float(lat), "longitude": float(lon)}
        if accuracy_m is not None:
            loc["horizontal_accuracy"] = max(0.0, min(float(accuracy_m), MAX_ACCURACY_M))
        try:
            _bot_call(cfg, "sendLocation", loc, opener)
            location_sent = True
        except TelegramError:
            pass  # the text (with coordinates) already arrived; the map pin is a bonus
    return {"ok": True, "mode": "direct", "message_id": msg.get("message_id"), "location_sent": location_sent}


def chat_ids(token: str, opener: Opener = urllib.request.urlopen) -> list[dict]:
    """Chats that recently wrote to the bot (getUpdates). Used once during setup."""
    r = _bot_call(TelegramConfig(token=token), "getUpdates", {"limit": 100}, opener)
    seen: dict = {}
    for upd in r:
        for key in ("message", "channel_post", "my_chat_member", "edited_message"):
            chat = (upd.get(key) or {}).get("chat")
            if chat:
                seen[chat["id"]] = {"chat_id": chat["id"], "type": chat.get("type"),
                                    "title": chat.get("title") or chat.get("username") or chat.get("first_name")}
    return list(seen.values())
