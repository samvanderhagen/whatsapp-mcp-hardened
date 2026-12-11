#!/usr/bin/env python3
"""Minimal MCP-over-HTTP client for whatsapp-mcp-ctl.

Usage: mcp_call.py <url> <method> [params-json]
Reads the Authorization header from the headersHelper given in $WMCP_TOKEN_HELPER
(the same script Claude Code uses), so the token never appears in argv or env.
Prints the JSON-RPC `result` on stdout; exits 1 with a message on stderr on error.
"""
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

PROTOCOL = "2025-06-18"


def auth_headers():
    helper = os.environ.get("WMCP_TOKEN_HELPER")
    if not helper:
        sys.exit("mcp_call: WMCP_TOKEN_HELPER is not set")
    out = subprocess.run([helper], capture_output=True, text=True, check=False)
    if out.returncode != 0:
        sys.exit(f"mcp_call: token helper failed: {out.stderr.strip()}")
    return json.loads(out.stdout)


def parse_body(raw, content_type, want_id=None):
    """Return the JSON-RPC message answering want_id (SSE may carry notifications first)."""
    text = raw.decode()
    if "text/event-stream" not in content_type:
        return json.loads(text)
    messages = [json.loads(line[5:].strip()) for line in text.splitlines()
                if line.startswith("data:") and line[5:].strip()]
    for msg in messages:
        if want_id is None or msg.get("id") == want_id:
            return msg
    raise ValueError(f"no reply with id {want_id} in event stream")


def post(url, payload, headers):
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode(),
        headers={
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            **headers,
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        body = resp.read()
        session = resp.headers.get("Mcp-Session-Id")
        if not body:
            return None, session
        return parse_body(body, resp.headers.get("Content-Type", ""), payload.get("id")), session


def call(url, method, params):
    headers = auth_headers()
    init, session = post(url, {
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {"protocolVersion": PROTOCOL, "capabilities": {},
                   "clientInfo": {"name": "whatsapp-mcp-ctl", "version": "1"}},
    }, headers)
    if init is None or "error" in init:
        raise RuntimeError(f"initialize failed: {init}")
    if session:
        headers["Mcp-Session-Id"] = session
    headers["MCP-Protocol-Version"] = PROTOCOL
    post(url, {"jsonrpc": "2.0", "method": "notifications/initialized"}, headers)
    reply, _ = post(url, {"jsonrpc": "2.0", "id": 2, "method": method,
                          "params": params}, headers)
    if reply is None or "error" in reply or "result" not in reply:
        raise RuntimeError(f"{method} failed: {reply}")
    return reply["result"]


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    params = json.loads(sys.argv[3]) if len(sys.argv) > 3 else {}
    try:
        result = call(sys.argv[1], sys.argv[2], params)
    except (urllib.error.URLError, RuntimeError, ValueError) as exc:
        sys.exit(f"mcp_call: {exc}")
    json.dump(result, sys.stdout)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
