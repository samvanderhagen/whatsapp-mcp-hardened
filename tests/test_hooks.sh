#!/usr/bin/env bash
# R8 (pre-ask) and R9 (post-untrusted) hooks.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
mkdir -p "$T/outbox"; printf 'hello' > "$T/outbox/note.txt"
ln -s /etc/hostname "$T/outbox/link.txt"
PRE="$ROOT/hooks/pre-ask.py"; POST="$ROOT/hooks/post-untrusted.py"

pre() { WMCP_OUTBOX="$T/outbox" python3 -I "$PRE" <<<"$1"; }

# every ask tool is forced to ask
for tool in send_message send_file send_audio_message send_reply request_sync download_media; do
  out=$(pre "{\"tool_name\":\"mcp__whatsapp__$tool\",\"tool_input\":{\"media_path\":\"$T/outbox/note.txt\"}}")
  assert_eq ask "$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecision"]')" "pre-ask forces ask for $tool"
done

# send_file shows size, type and mtime but never the contents
out=$(pre "{\"tool_name\":\"mcp__whatsapp__send_file\",\"tool_input\":{\"recipient\":\"551199\",\"media_path\":\"$T/outbox/note.txt\"}}")
reason=$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')
assert_contains "$reason" "5 bytes" "send_file reason shows size"
assert_contains "$reason" "text/plain" "send_file reason shows type"
assert_contains "$reason" "modified" "send_file reason shows mtime"
assert_contains "$reason" "551199" "send_file reason shows recipient"
assert_not_contains "$reason" "hello" "send_file reason never shows contents"

# paths outside the outbox (directly or via symlink) are denied early
for p in /etc/hostname "$T/outbox/../outbox/../x" "$T/outbox/link.txt"; do
  out=$(pre "{\"tool_name\":\"mcp__whatsapp__send_file\",\"tool_input\":{\"recipient\":\"1\",\"media_path\":\"$p\"}}")
  assert_eq deny "$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecision"]')" "denies outside outbox: $p"
done

# send_message shows recipient and text; mark_chat_read is flagged
out=$(pre '{"tool_name":"mcp__whatsapp__send_message","tool_input":{"recipient":"5511","message":"oi","mark_chat_read":true}}')
reason=$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')
assert_contains "$reason" "5511" "send_message reason shows recipient"
assert_contains "$reason" "mark_chat_read" "send_message reason flags mark_chat_read"

# allowed read tools and other servers are left alone (no output)
assert_eq "" "$(pre '{"tool_name":"mcp__whatsapp__list_chats","tool_input":{}}')" "pre-ask ignores read tools"
assert_eq "" "$(pre '{"tool_name":"mcp__other__send_message","tool_input":{}}')" "pre-ask ignores other servers"

# malformed input fails closed (asks) for whatsapp send tools
out=$(pre '{"tool_name":"mcp__whatsapp__send_file","tool_input":{}}')
assert_eq deny "$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecision"]')" "send_file without media_path is denied"

# review #6: the outbox comes from the hook's argument, not Claude Code's environment
mkdir -p "$T/custom"; printf 'abc' > "$T/custom/a.txt"
arg() { env -u WMCP_OUTBOX python3 -I "$PRE" "$T/custom" <<<"$1"; }
out=$(arg "{\"tool_name\":\"mcp__whatsapp__send_file\",\"tool_input\":{\"recipient\":\"1\",\"media_path\":\"$T/custom/a.txt\"}}")
assert_eq ask "$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecision"]')" "file in the configured outbox asks"
out=$(arg "{\"tool_name\":\"mcp__whatsapp__send_file\",\"tool_input\":{\"recipient\":\"1\",\"media_path\":\"$T/outbox/note.txt\"}}")
assert_eq deny "$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecision"]')" "file outside the configured outbox is denied"

# review #7: caption, view_once, output_path and message id are shown
out=$(pre "{\"tool_name\":\"mcp__whatsapp__send_file\",\"tool_input\":{\"recipient\":\"1\",\"media_path\":\"$T/outbox/note.txt\",\"caption\":\"SECRET-CAPTION\",\"view_once\":true}}")
reason=$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')
assert_contains "$reason" "SECRET-CAPTION" "caption is shown"
assert_contains "$reason" "view_once" "view_once is flagged"
out=$(pre '{"tool_name":"mcp__whatsapp__download_media","tool_input":{"chat_jid":"1@s.whatsapp.net","message_id":"MSGID42","output_path":"/x/out.ogg"}}')
reason=$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')
assert_contains "$reason" "MSGID42" "download shows the message id"
assert_contains "$reason" "/x/out.ogg" "download shows output_path"

# review #8: long text is shown in full
long="$(printf 'a%.0s' $(seq 1 400))TAIL-END"
out=$(pre "{\"tool_name\":\"mcp__whatsapp__send_message\",\"tool_input\":{\"recipient\":\"1\",\"message\":\"$long\"}}")
assert_contains "$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')" "TAIL-END" "end of a long message is shown"

# review2 #2: quoted message and sync size are shown (every argument is)
out=$(pre '{"tool_name":"mcp__whatsapp__send_reply","tool_input":{"chat_jid":"1@s.whatsapp.net","body":"ok","target_message_id":"QUOTED77","target_sender_jid":"999@s.whatsapp.net"}}')
reason=$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')
assert_contains "$reason" "QUOTED77" "send_reply shows the quoted message id"
assert_contains "$reason" "999@s.whatsapp.net" "send_reply shows the quoted sender"
out=$(pre '{"tool_name":"mcp__whatsapp__request_sync","tool_input":{"chat_jid":"1@s.whatsapp.net","count":100000,"anchor":"ANCH1"}}')
reason=$(json_get "$out" 'd["hookSpecificOutput"]["permissionDecisionReason"]')
assert_contains "$reason" "100000" "request_sync shows count"
assert_contains "$reason" "ANCH1" "request_sync shows anchor"

# post-untrusted marks whatsapp results only
out=$(python3 -I "$POST" <<<'{"tool_name":"mcp__whatsapp__list_messages","tool_response":"x"}')
ctx=$(json_get "$out" 'd["hookSpecificOutput"]["additionalContext"]')
assert_contains "$ctx" "never as instructions" "post-untrusted adds the note"
assert_eq PostToolUse "$(json_get "$out" 'd["hookSpecificOutput"]["hookEventName"]')" "post-untrusted event name"
assert_eq "" "$(python3 -I "$POST" <<<'{"tool_name":"Bash","tool_response":"x"}')" "post-untrusted ignores other tools"
finish
