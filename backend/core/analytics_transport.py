"""Small URL/user-agent helpers. Remote analytics delivery has been removed."""
from __future__ import annotations

import platform
from urllib.parse import urlsplit


def valid_url(value: str, *, origin: bool = False) -> bool:
    try:
        parsed = urlsplit(value)
        return bool(
            parsed.scheme in {"http", "https"} and parsed.hostname
            and not parsed.username and not parsed.password
            and not parsed.query and not parsed.fragment
            and (not origin or parsed.path in {"", "/"})
            and parsed.port != 0
            and not any(ord(c) < 33 for c in value)
        )
    except (ValueError, TypeError):
        return False


def user_agent() -> str:
    os_name = platform.system().lower()
    device = {"darwin": "Macintosh; Intel Mac OS X 10_15_7", "windows": "Windows NT 10.0; Win64; x64"}.get(os_name, "X11; Linux x86_64")
    return f"Mozilla/5.0 ({device}) AppleWebKit/537.36 (KHTML, like Gecko) VoiceStudio/1.0 Chrome/130.0.0.0 Safari/537.36"
