"""No proxy, redirect handling or hostname lookup for local alerts."""
from datetime import datetime, timezone
from http.client import HTTPConnection, HTTPSConnection, HTTPException
import json
import re
from urllib.parse import urlsplit


def endpoint(value):
    if not value or re.search(r"[\s\x00-\x1f#\\]", value):
        return None
    try:
        url = urlsplit(value)
        if url.scheme not in ("http", "https") or url.port == 0:
            return None
        if not re.fullmatch(r"(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?",
                            url.netloc.lower()):
            return None
        host = "127.0.0.1" if url.hostname == "localhost" else url.hostname
        return url.scheme, host, url.port, (url.path or "/") + (
            "?" + url.query if url.query else "")
    except ValueError:
        return None


def notify(value):
    address = endpoint(value)
    if not address:
        return False
    scheme, host, port, path = address
    client = HTTPSConnection if scheme == "https" else HTTPConnection
    conn = client(host, port, timeout=3)
    body = json.dumps(dict(nodo="linux", modulo="dictado-apliarte",
                           tipo="microfono", nivel="aviso",
                           mensaje="Revisa el micrófono y los permisos",
                           timestamp=datetime.now(timezone.utc).isoformat()))
    try:
        conn.request("POST", path, body, {"Content-Type": "application/json"})
        return 200 <= conn.getresponse().status < 300
    except (HTTPException, OSError, ValueError):
        return False
    finally:
        conn.close()
