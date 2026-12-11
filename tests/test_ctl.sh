#!/usr/bin/env bash
# R1a, R21, R22, R23: whatsapp-mcp-ctl behaviour with systemctl/claude stubbed out.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
CTL="$ROOT/scripts/whatsapp-mcp-ctl"
mkdir -p "$T/stub" "$T/data/store" "$T/data/bin" "$T/outbox" "$T/folder/.claude" "$T/units"
printf 'x' > "$T/data/store/messages.db"; printf 'old' > "$T/data/bin/whatsapp-mcp"
# stub systemctl: unit state comes from $STUB_ACTIVE; every call is logged
cat > "$T/stub/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >> "$STUB_LOG"
if [[ "$*" == *is-active* ]]; then echo "${STUB_ACTIVE:-inactive}"; [[ "${STUB_ACTIVE:-}" == active ]]; exit; fi
exit 0
EOF
# shellcheck disable=SC2016  # literal script text for the stub
printf '#!/usr/bin/env bash\necho "claude $*" >> "$STUB_LOG"\n' > "$T/stub/claude"
chmod +x "$T/stub/"*
export PATH="$T/stub:$PATH" STUB_LOG="$T/log" WMCP_DATA="$T/data" WMCP_OUTBOX="$T/outbox" \
  WMCP_FOLDER="$T/folder" WMCP_UNITS="$T/units"

# R1a: pair refuses while the daemon is running
out=$(STUB_ACTIVE=active "$CTL" pair 2>&1); rc=$?
assert_eq 1 "$rc" "pair refuses while whatsapp-mcp is active"
assert_contains "$out" "stop" "pair says to stop the unit"

# R23: unlink --dry-run lists everything and deletes nothing
out=$("$CTL" unlink --dry-run 2>&1)
for item in "$T/data" "$T/units/whatsapp-mcp.service" "$T/units/whisper-server.service" \
            "$T/folder/.claude" "claude mcp remove" "$T/outbox" "linked device"; do
  assert_contains "$out" "$item" "unlink dry-run mentions $item"
done
kept=no; [[ -d "$T/data" && -f "$T/data/store/messages.db" ]] && kept=yes
assert_eq yes "$kept" "dry-run kept the data"
assert_not_contains "$(cat "$T/log" 2>/dev/null)" "disable" "dry-run disabled nothing"

# R22: update --dry-run backs up store and binary without building
out=$("$CTL" update --dry-run 2>&1)
assert_contains "$out" "backup" "update dry-run reports the backup"
b=$(find "$T/data/backup" -name messages.db | head -1)
assert_contains "$b" "/backup/" "store copied to backup/"
assert_eq "old" "$(cat "$T/data/bin/whatsapp-mcp.prev" 2>/dev/null)" "current binary kept as .prev"
mode=$(stat -c '%a' "$(dirname "$(dirname "$b")")")
assert_eq 700 "$mode" "backup dir is 0700"

# R22: rollback restores binary and store from the latest backup
printf 'new' > "$T/data/bin/whatsapp-mcp"; printf 'changed' > "$T/data/store/messages.db"
"$CTL" rollback --yes >/dev/null 2>&1
assert_eq old "$(cat "$T/data/bin/whatsapp-mcp")" "rollback restores binary"
assert_eq x "$(cat "$T/data/store/messages.db")" "rollback restores store"

# R21: status prints all sections even when everything is down
out=$("$CTL" status 2>&1)
for s in "whatsapp-mcp.service" "whisper-server.service" "readyz" "connection_state" "store size" "free disk"; do
  assert_contains "$out" "$s" "status shows $s"
done
finish
