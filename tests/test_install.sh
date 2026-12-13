#!/usr/bin/env bash
# R2, R5 (review #5): init-dirs creates a valid token and fails when openssl fails.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
mkdir -p "$T/stub"; printf '#!/bin/sh\nexit 1\n' > "$T/stub/openssl"; chmod +x "$T/stub/openssl"

WMCP_DATA="$T/d1" WMCP_OUTBOX="$T/o1" "$ROOT/scripts/install.sh" init-dirs >/dev/null 2>&1
assert_eq 0 $? "init-dirs succeeds"
tok=$(sed -n 's/^WHATSAPP_MCP_TOKEN=//p' "$T/d1/secrets.env")
assert_eq 64 "${#tok}" "token is 64 characters"
assert_eq 600 "$(stat -c '%a' "$T/d1/secrets.env")" "secrets.env is 0600"

PATH="$T/stub:$PATH" WMCP_DATA="$T/d2" WMCP_OUTBOX="$T/o2" "$ROOT/scripts/install.sh" init-dirs >/dev/null 2>&1
rc=$?
assert_eq 1 "$rc" "init-dirs fails when openssl fails"
[[ -e "$T/d2/secrets.env" ]] && r=written || r=absent
assert_eq absent "$r" "no empty secrets.env is left behind"

codex_folder="$T/Codex project"
codex_data="$T/data with spaces"
codex_outbox="$T/owner's outbox"
register_codex() {
    WMCP_DATA="$codex_data" WMCP_OUTBOX="$codex_outbox" WMCP_CODEX_FOLDER="$codex_folder" \
        "$ROOT/scripts/install.sh" register-codex
}
register_codex >/dev/null 2>&1
assert_eq 1 $? "Codex registration requires the installed helper and hook"
mkdir -p "$codex_data/bin" "$codex_data/hooks"
cp "$ROOT/scripts/token-header" "$codex_data/bin/"
cp "$ROOT/hooks/post-untrusted.py" "$codex_data/hooks/"
register_codex >/dev/null
assert_eq 0 $? "Codex registration creates a project config"
codex_config="$codex_folder/.codex/config.toml"
python3 -I - "$codex_config" "$ROOT/templates" "$codex_data" "$codex_outbox" <<'PY'
import shlex
import sys
import tomllib
from pathlib import Path

config, templates, data, outbox = sys.argv[1:]
with open(config, "rb") as file:
    config = tomllib.load(file)

read_tools = (Path(templates) / "tools.allow").read_text().split()
ask_tools = (Path(templates) / "tools.ask").read_text().split()
server = config["mcp_servers"]["whatsapp"]
assert server["url"] == "http://127.0.0.1:8765/mcp"
assert shlex.split(server["http_headers_helper"]) == [
    "env", f"WMCP_DATA={data}", f"{data}/bin/token-header",
]
assert set(server["enabled_tools"]) == set(read_tools + ask_tools)
assert server["default_tools_approval_mode"] == "prompt"
assert server["tools"] == {tool: {"approval_mode": "approve"} for tool in read_tools}
assert config["permissions"]["whatsapp"]["filesystem"] == {data: "deny", outbox: "deny"}
hook = config["hooks"]["PostToolUse"][0]["hooks"][0]
assert shlex.split(hook["command"]) == ["python3", "-I", f"{data}/hooks/post-untrusted.py"]
PY
assert_eq 0 $? "Codex config loads and applies the shared tool lists and private paths"
cp "$codex_config" "$T/config.before"
register_codex >/dev/null
assert_eq 0 $? "Codex registration can be repeated"
cmp -s "$T/config.before" "$codex_config"
assert_eq 0 $? "Codex registration is idempotent"
printf 'model = "existing"\n' > "$codex_config"
register_codex >/dev/null 2>&1
assert_eq 1 $? "Codex registration refuses an existing unmanaged config"
assert_eq 'model = "existing"' "$(cat "$codex_config")" "existing Codex config is preserved"
finish
