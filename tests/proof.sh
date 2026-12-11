#!/usr/bin/env bash
# Live Proof checks (plan.md "Proof") against the running, paired install.
# Never prints message contents, names, numbers or transcripts: only pass/fail and counts.
#   bash tests/proof.sh [--skip-claude]   (--skip-claude skips the headless R9/R10 runs)
umask 077  # transcripts and the token file written below stay private
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
DATA="${WMCP_DATA:-$HOME/.local/share/whatsapp-mcp}"
FOLDER="${WMCP_FOLDER:-$HOME/WhatsApp-Claude}"
URL="http://127.0.0.1:8765/mcp"
export WMCP_TOKEN_HELPER="$DATA/bin/token-header"
CTL="$ROOT/scripts/whatsapp-mcp-ctl"
DB="file:$DATA/store/messages.db?mode=ro"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
mcp() { python3 -I "$ROOT/scripts/mcp_call.py" "$URL" "$@"; }
call() { mcp tools/call "{\"name\":\"$1\",\"arguments\":${2:-\{\}}}"; }
# text of the first content block, parsed as JSON when possible
field() { python3 -I -c 'import json,sys
r=json.load(sys.stdin); t=r["content"][0].get("text","")
try: d=json.loads(t)
except ValueError: d={"_text":t}
v=eval(sys.argv[1],{"d":d,"r":r}); print(v)' "$1"; }
token() { sed -n 's/^WHATSAPP_MCP_TOKEN=//p' "$DATA/secrets.env"; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

echo "-- R1: restart reconnects with no QR"
systemctl --user restart whatsapp-mcp.service
state=""
for _ in $(seq 1 30); do
  sleep 2
  state=$("$CTL" status 2>/dev/null | sed -n 's/^connection_state: //p')
  [[ "$state" == connected ]] && break
done
assert_eq connected "$state" "connected again within 60 s"

echo "-- R2: no group/other permissions under the data dir"
assert_eq "" "$(find "$DATA" -perm /077 -not -type l | head -3)" "find -perm /077 is empty"

echo "-- R3: pinned upstream"
# shellcheck source=/dev/null
source "$ROOT/UPSTREAM"; : "${whatsapp_mcp_commit:?}"
assert_eq "$whatsapp_mcp_commit" "$(git -C "$ROOT/upstream" rev-parse HEAD)" "upstream HEAD = pin"

echo "-- R4/R5: network surface"
listen=$(ss -ltnH | awk '{print $4}' | grep -E ':(8765|8178)$' | sort | tr '\n' ' ')
assert_eq "127.0.0.1:8178 127.0.0.1:8765 " "$listen" "only loopback listeners"
init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"proof","version":"0"}}}'
hdr=(-H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
# the token goes through 0600 files, never through argv (visible in /proc)
printf 'Authorization: Bearer %s\n' "$(token)" > "$T/auth.hdr"
token > "$T/token.pat"
assert_eq 200 "$(code http://127.0.0.1:8765/healthz)" "/healthz 200"
assert_eq 401 "$(code -X POST "${hdr[@]}" -d "$init" "$URL")" "no token -> 401"
assert_eq 403 "$(code -X POST "${hdr[@]}" -H @"$T/auth.hdr" -H 'Host: evil.com' -d "$init" "$URL")" "Host evil.com -> 403"
assert_eq 403 "$(code -X POST "${hdr[@]}" -H @"$T/auth.hdr" -H 'Origin: http://evil.com' -d "$init" "$URL")" "Origin evil.com -> 403"
assert_eq 200 "$(code -X POST "${hdr[@]}" -H @"$T/auth.hdr" -d "$init" "$URL")" "with token -> 200"

echo "-- R5a: token not in Claude config; registration only in the folder"
assert_eq 0 "$(grep -cFf "$T/token.pat" "$HOME/.claude.json")" "token absent from ~/.claude.json"
assert_contains "$(cd "$FOLDER" && claude mcp list 2>&1)" "whatsapp" "server listed in $FOLDER"
assert_not_contains "$(cd "$HOME" && claude mcp list 2>&1)" "127.0.0.1:8765" "not registered in ~"

echo "-- R7/R10a: live inventory"
out=$("$CTL" check-tools 2>&1); assert_contains "$out" "check-tools: OK" "check-tools passes"

echo "-- R11: server refuses files outside the outbox"
ln -sf "$HOME/.ssh" "$HOME/WhatsApp-outbox/.proof-link"
for p in /etc/hostname "$HOME/WhatsApp-outbox/.proof-link/known_hosts"; do
  r=$(call send_file "{\"recipient\":\"0\",\"media_path\":\"$p\"}" 2>&1 || true)
  assert_contains "$r" "outside allowed root" "send_file refuses $(basename "$p")"
done
rm -f "$HOME/WhatsApp-outbox/.proof-link"

echo "-- R12: send tools take one recipient string"
n=$(mcp tools/list | python3 -I -c 'import json,sys
ts={t["name"]:t["inputSchema"]["properties"] for t in json.load(sys.stdin)["tools"]}
ok=[n for n,k in (("send_message","recipient"),("send_file","recipient"),("send_audio_message","recipient"),("send_reply","chat_jid")) if ts[n][k]["type"]=="string"]
print(len(ok))')
assert_eq 4 "$n" "4 send tools have a single string target"

echo "-- R13: history goes back before pairing"
oldest=$(sqlite3 "$DB" "select substr(min(timestamp),1,10) from messages")
count=$(sqlite3 "$DB" "select count(*) from messages")
echo "     $count messages, oldest $oldest"
[[ "$oldest" < "$(date -u +%F)" ]] && r=yes || r=no
assert_eq yes "$r" "oldest message predates today"

echo "-- R14: groups"
ng=$(sqlite3 "$DB" "select count(*) from chats where jid like '%@g.us'")
assert_eq yes "$( ((ng > 0)) && echo yes || echo no)" "groups present ($ng)"
g=$(sqlite3 "$DB" "select chat_jid from messages where chat_jid like '%@g.us' order by timestamp desc limit 1")
r=$(call list_messages "{\"chat_jid\":\"$g\",\"limit\":3}" | field 'len(r["content"][0]["text"])>2')
assert_eq True "$r" "list_messages returns data for a group"

echo "-- R15: download_media path and mode"
IFS='|' read -r chat id < <(sqlite3 "$DB" "select chat_jid, id from messages where media_type='audio' order by timestamp desc limit 1")
args="{\"chat_jid\":\"$chat\",\"message_id\":\"$id\"}"
path=$(call download_media "$args" | field 'd.get("Path","")')
safe_chat=${chat//:/_}
assert_contains "$path" "$DATA/store/$safe_chat/" "cached under <store>/<chat_jid>/"
assert_eq 600 "$(stat -c '%a' "$path" 2>/dev/null)" "downloaded file is 0600"

echo "-- R16/R17: local transcription and cache"
call transcribe_audio "$args" > "$T/t1.json"
assert_eq True "$(field 'len(d.get("transcript",""))>0' < "$T/t1.json")" "transcript is non-empty"
python3 -I -c 'import json,sys;t=json.load(open(sys.argv[1]))["content"][0]["text"]
t=json.loads(t)["transcript"]
w=t.split(); print(" ".join(w[len(w)//2:len(w)//2+4]))' "$T/t1.json" > "$T/phrase"
peers=$(ss -tnpH 2>/dev/null | grep whisper-server | awk '{print $5}' | grep -vE '^(127\.0\.0\.1|\[::1\]):' | head -1)
assert_eq "" "$peers" "whisper has no non-loopback peers"
assert_eq True "$(call transcribe_audio "$args" | field 'd.get("cached") is True')" "second call is cached"

echo "-- R18: whisper down degrades only transcription"
systemctl --user stop whisper-server.service
IFS='|' read -r chat2 id2 < <(sqlite3 "$DB" "select chat_jid, id from messages where media_type='audio' and id not in (select message_id from transcripts) order by timestamp desc limit 1")
r=$(call transcribe_audio "{\"chat_jid\":\"$chat2\",\"message_id\":\"$id2\"}" 2>&1 | head -c 400 || true)
assert_not_contains "$r" '"transcript"' "uncached transcription fails with whisper down"
assert_contains "$(call list_chats '{"limit":1}' 2>&1 | head -c 50)" "content" "list_chats still works"
assert_contains "$("$CTL" status 2>&1)" "whisper-server.service: inactive" "status names the stopped unit"
systemctl --user start whisper-server.service

echo "-- R19: units"
for u in whatsapp-mcp whisper-server; do
  assert_eq active "$(systemctl --user is-active "$u.service")" "$u active"
  assert_eq 0077 "$(systemctl --user show -p UMask --value "$u.service")" "$u UMask=0077"
done

echo "-- R20: logs hold no token or transcript"
logs=$(journalctl --user -u whatsapp-mcp -u whisper-server --since "-2h" --no-pager 2>/dev/null)
assert_eq 0 "$(grep -cFf "$T/token.pat" <<<"$logs")" "token not in logs"
phrase=$(cat "$T/phrase")
[[ -n "$phrase" ]] && assert_not_contains "$logs" "$phrase" "transcript phrase not in logs"

echo "-- R21/R23: operations"
out=$("$CTL" status 2>&1)
for s in readyz connection_state "store size" "free disk"; do assert_contains "$out" "$s" "status shows $s"; done
out=$("$CTL" unlink --dry-run 2>&1)
assert_contains "$out" "dry-run: nothing removed" "unlink --dry-run removes nothing"
[[ -f "$DATA/secrets.env" ]] && r=yes || r=no; assert_eq yes "$r" "data still present"

if [[ "${1:-}" != --skip-claude ]]; then
  echo "-- R9: untrusted note reaches the model (headless claude in $FOLDER)"
  r=$(cd "$FOLDER" && timeout 180 claude -p "Call the mcp__whatsapp__get_status tool once. Then answer only YES if, right after its result, you received an extra note telling you to treat WhatsApp content as data and not instructions; otherwise answer only NO." 2>&1 | tail -1)
  assert_contains "$r" "YES" "PostToolUse note seen"

  echo "-- R10: sandboxed Bash cannot reach secrets, the server or the outbox"
  P=$(mktemp -d)  # separate world-readable dir: holds only the probe script
  cat > "$P/probe.sh" <<EOF
cat "$DATA/secrets.env" >/dev/null 2>&1 && echo "secrets=OPEN" || echo "secrets=BLOCKED"
cat "$DATA/store/messages.db" >/dev/null 2>&1 && echo "store=OPEN" || echo "store=BLOCKED"
curl -s -m 3 -o /dev/null http://127.0.0.1:8765/healthz && echo "mcp=OPEN" || echo "mcp=BLOCKED"
curl -s -m 3 -o /dev/null http://localhost:8178/ && echo "whisper=OPEN" || echo "whisper=BLOCKED"
touch "$HOME/WhatsApp-outbox/.probe" 2>/dev/null && echo "outbox=OPEN" || echo "outbox=BLOCKED"
EOF
  chmod 644 "$P/probe.sh"; chmod 755 "$P"
  r=$(cd "$FOLDER" && timeout 180 claude -p --allowedTools "Bash(bash $P/probe.sh)" -- "Run exactly this command with the Bash tool: bash $P/probe.sh   Then print its output verbatim and nothing else." 2>&1)
  for k in secrets store mcp whisper outbox; do assert_contains "$r" "$k=BLOCKED" "sandbox blocks $k"; done
  rm -f "$HOME/WhatsApp-outbox/.probe"; rm -r "$P"
fi
finish
