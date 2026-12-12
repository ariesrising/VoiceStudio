#!/usr/bin/env python3
"""Generate private app-intake build metadata; never print supplied values."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]


def valid_host(value):
    if not isinstance(value, str) or len(value.encode("utf-8")) > 1988 or re.search(r"[\x00-\x20]", value):
        return False
    try:
        parsed = urlsplit(value)
        port = parsed.port
        literal = parsed.netloc.rsplit(":", 1)[0] if port is not None else parsed.netloc
        return bool(parsed.hostname) and not parsed.username and not parsed.password and not parsed.query and not parsed.fragment and parsed.path in ("", "/") and (
            parsed.scheme == "https" or parsed.scheme == "http" and literal.lower() in {"localhost", "127.0.0.1", "[::1]"}
        )
    except (ValueError, UnicodeError):
        return False


def generated_config(env=None):
    """Supermetry intake removed in this fork: never embed an app id, ingest key or host."""
    return {"diagnostics": {"sessionPings": False}}


def write_config(path, env=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    # O_TRUNC replaces metadata on every build, including credential-free builds.
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        json.dump(generated_config(env), stream, separators=(",", ":"))
        stream.write("\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "config/supermetry-app.generated.json")
    write_config(parser.parse_args().output)
