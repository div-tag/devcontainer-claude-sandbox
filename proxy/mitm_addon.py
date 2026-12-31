"""Swap "placeholder:<SECRET>" for the real value, only on hosts a rule allows for that secret."""
import base64
import re

from mitmproxy import http

RULES = []
with open("/etc/devsandbox/rules.conf") as fh:
    for line in fh:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        f = line.split()
        if len(f) >= 5:
            RULES.append({"host": f[1].lower(), "secret": f[2], "path": re.compile(f[4])})


def secret(name):
    try:
        with open("/run/secrets/" + name) as fh:
            return fh.read().strip()
    except OSError:
        return None


def swap(value, rules):
    """Return (new_value, missing_secret_name)."""
    for r in rules:
        token = "placeholder:" + r["secret"]
        if token in value:
            real = secret(r["secret"])
            if real is None:
                return value, r["secret"]
            value = value.replace(token, real)
    return value, None


def request(flow: http.HTTPFlow) -> None:
    host = flow.request.pretty_host.lower()
    rules = [r for r in RULES if r["host"] == host]
    if not rules:
        return
    path = flow.request.path.split("?", 1)[0]
    if not any(r["path"].match(path) for r in rules):
        flow.response = http.Response.make(403, b"blocked by devsandbox rules\n")
        return
    for name, value in list(flow.request.headers.items()):
        if name.lower() == "authorization" and value[:6].lower() == "basic ":
            try:
                decoded = base64.b64decode(value[6:]).decode()
            except Exception:
                continue
            new, missing = swap(decoded, rules)
            if new != decoded:
                flow.request.headers[name] = "Basic " + base64.b64encode(new.encode()).decode()
            continue
        new, missing = swap(value, rules)
        if missing:
            flow.response = http.Response.make(503, ("secret %s not configured\n" % missing).encode())
            return
        if new != value:
            flow.request.headers[name] = new
