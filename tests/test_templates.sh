#!/usr/bin/env bash
# R4, R6, R7, R10, R16, R19: rendered units and settings have the required properties.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
H="$T/home"
HOME="$H" "$ROOT/scripts/install.sh" render "$T/out" >/dev/null
assert_eq 0 $? "render succeeds"

unit="$T/out/whatsapp-mcp.service"; wunit="$T/out/whisper-server.service"; s="$T/out/settings.json"
leftover=$(grep -l '{{' "$T"/out/* 2>/dev/null)
assert_eq "" "$leftover" "no unrendered placeholders"

u=$(cat "$unit"); w=$(cat "$wunit")
assert_contains "$u" "UMask=0077" "whatsapp unit UMask"
assert_contains "$u" "serve -addr 127.0.0.1:8765 -allow-remote" "whatsapp unit loopback addr + auth"
assert_contains "$u" "-store $H/.local/share/whatsapp-mcp/store serve" "-store before serve"
assert_contains "$u" "EnvironmentFile=$H/.local/share/whatsapp-mcp/secrets.env" "token from secrets.env"
assert_contains "$u" "WHATSAPP_MCP_MEDIA_ROOT=$H/WhatsApp-outbox" "outbox media root"
assert_contains "$u" "WHATSAPP_MCP_TRANSCRIBE_URL=http://127.0.0.1:8178" "transcribe url"
assert_contains "$u" "WHATSAPP_MCP_TRANSCRIBE_LANGUAGE=pt" "transcribe language"
assert_not_contains "$u" "WHATSAPP_MCP_ADDR" "no WHATSAPP_MCP_ADDR"
assert_not_contains "$u" "WHATSAPP_MCP_DEBUG" "debug off"
assert_contains "$w" "UMask=0077" "whisper unit UMask"
assert_contains "$w" "--host 127.0.0.1 --port 8178" "whisper loopback"
assert_contains "$w" "-m $H/.local/share/whatsapp-mcp/whisper/ggml-small.bin" "absolute model path"
assert_contains "$w" "-l pt --convert --inference-path /v1/audio/transcriptions" "whisper flags"
assert_contains "$w" "StandardOutput=null" "whisper stdout dropped"
assert_contains "$w" "WorkingDirectory=$H/.local/share/whatsapp-mcp/whisper" "whisper workdir"

check() { python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print($1)" "$s"; }
assert_eq default "$(check 'd["permissions"]["defaultMode"]')" "defaultMode default"
assert_eq disable "$(check 'd["permissions"]["disableBypassPermissionsMode"]')" "bypass disabled"
assert_eq True "$(check 'd["sandbox"]["enabled"]')" "sandbox on"
assert_eq False "$(check 'd["sandbox"].get("allowUnsandboxedCommands", True)')" "no unsandboxed escape"
assert_eq 0 "$(check 'sum(1 for r in d["permissions"]["allow"] if "*" in r)')" "no wildcard in allow"
assert_eq 11 "$(check 'sum(1 for r in d["permissions"]["allow"] if r.startswith("mcp__whatsapp__"))')" "11 allowed tools"
assert_eq 6 "$(check 'len(d["permissions"]["ask"])')" "6 ask tools"
assert_eq True "$(check '"ReadMcpResourceTool" in d["permissions"]["deny"]')" "resource reads denied"
assert_eq True "$(check '"Read(/'"$H"'/.local/share/whatsapp-mcp/**)" in d["permissions"]["deny"]')" "data dir Read deny uses // path"
assert_eq True "$(check 'any(r == "Edit(/'"$H"'/WhatsApp-outbox/**)" for r in d["permissions"]["deny"])')" "outbox Edit deny uses // path"
assert_eq 0 "$(check 'sum(1 for r in d["permissions"]["deny"] if r.startswith("Write("))')" "no ignored Write() rules"
assert_eq 0 "$(check 'sum(1 for r in d["permissions"]["allow"] if r.startswith("Bash"))')" "no Bash allow rules"
assert_eq True "$(check '"pre-ask.py" in json.dumps(d["hooks"]["PreToolUse"])')" "pre-ask hook wired"
assert_eq True "$(check '"post-untrusted.py" in json.dumps(d["hooks"]["PostToolUse"])')" "post-untrusted hook wired"
assert_eq True "$(check '"'"$H"'/.local/share/whatsapp-mcp/hooks/" in json.dumps(d["hooks"])')" "hooks run from the data dir"
# review #6: a custom outbox reaches the hook command
HOME="$H" WMCP_OUTBOX="$T/my-out" "$ROOT/scripts/install.sh" render "$T/out2" >/dev/null
cmd=$(json_get "$(cat "$T/out2/settings.json")" 'd["hooks"]["PreToolUse"][0]["hooks"][0]["command"]')
assert_contains "$cmd" "pre-ask.py $T/my-out" "hook command carries the outbox"
finish
