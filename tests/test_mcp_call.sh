#!/usr/bin/env bash
# review2 #4: mcp_call picks the SSE message whose id matches, not the first data line.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d)
cat > "$T/server.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if "id" not in req:
            self.send_response(202); self.end_headers(); return
        if req["method"] == "initialize":
            msgs = [{"jsonrpc": "2.0", "id": req["id"], "result": {}}]
        else:
            msgs = [{"jsonrpc": "2.0", "method": "notifications/message", "params": {"level": "info"}},
                    {"jsonrpc": "2.0", "id": req["id"], "result": {"answer": 42}}]
        body = "".join(f"event: message\ndata: {json.dumps(m)}\n\n" for m in msgs).encode()
        self.send_response(200); self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
s = HTTPServer(("127.0.0.1", 0), H); print(s.server_port, flush=True); s.serve_forever()
PY
python3 -I "$T/server.py" > "$T/port" & pid=$!
trap 'kill $pid; rm -r "$T"' EXIT
for _ in $(seq 1 50); do [[ -s "$T/port" ]] && break; sleep 0.1; done
printf '#!/bin/sh\necho "{}"\n' > "$T/helper"; chmod +x "$T/helper"
out=$(WMCP_TOKEN_HELPER="$T/helper" python3 -I "$ROOT/scripts/mcp_call.py" "http://127.0.0.1:$(cat "$T/port")/mcp" tools/list 2>&1)
assert_eq 42 "$(json_get "$out" 'd["answer"]')" "result taken from the matching id, after a notification"
assert_not_contains "$out" "Traceback" "no Python traceback"
finish
