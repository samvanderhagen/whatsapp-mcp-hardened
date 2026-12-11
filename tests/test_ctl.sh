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
assert_eq "old" "$(cat "$(dirname "$(dirname "$b")")/whatsapp-mcp" 2>/dev/null)" "current binary copied into the backup"
# review #3: a dry-run never touches the rollback binary
assert_eq absent "$([[ -e "$T/data/bin/whatsapp-mcp.prev" ]] && echo present || echo absent)" "dry-run leaves bin/.prev alone"
mode=$(stat -c '%a' "$(dirname "$(dirname "$b")")")
assert_eq 700 "$mode" "backup dir is 0700"

# review2 #1: a dry-run never copies the store while the daemon is running
n_before=$(find "$T/data/backup" -mindepth 1 -maxdepth 1 | wc -l)
out=$(STUB_ACTIVE=active "$CTL" update --dry-run 2>&1)
assert_eq "$n_before" "$(find "$T/data/backup" -mindepth 1 -maxdepth 1 | wc -l)" "no backup taken from a running daemon"
assert_contains "$out" "running" "dry-run explains why it skipped the backup"

# R22: rollback restores binary and store from the latest backup
printf 'new' > "$T/data/bin/whatsapp-mcp"; printf 'changed' > "$T/data/store/messages.db"
"$CTL" rollback --yes >/dev/null 2>&1
assert_eq old "$(cat "$T/data/bin/whatsapp-mcp")" "rollback restores binary"
assert_eq x "$(cat "$T/data/store/messages.db")" "rollback restores store"

# review #4: an incomplete (newer) backup is never restored and the store survives
mkdir -p "$T/data/backup/29991231-000000/store"; printf 'partial' > "$T/data/backup/29991231-000000/store/messages.db"
printf 'live' > "$T/data/store/messages.db"
"$CTL" rollback --yes >/dev/null 2>&1
assert_eq x "$(cat "$T/data/store/messages.db")" "rollback skips the incomplete backup"
assert_eq absent "$([[ -e "$T/data/store.rollback-old" ]] && echo present || echo absent)" "old store removed only after success"

# review #1/#2: update with stubbed build and MCP client
F="$ROOT/tests/fixtures"
cat > "$T/stub/mcp" <<EOF2
#!/usr/bin/env bash
case "\$2" in tools/list) cat "$F/tools_list.json";; resources/templates/list) cat "$F/resource_templates.json";; esac
EOF2
# shellcheck disable=SC2016  # literal script text for the stub
printf '#!/usr/bin/env bash\n[[ "$1" == build-upstream ]] && exit "${STUB_BUILD_RC:-0}"\n' > "$T/stub/install"
chmod +x "$T/stub/mcp" "$T/stub/install"
export WMCP_INSTALL="$T/stub/install" WMCP_MCP_CALL="$T/stub/mcp" WMCP_SETTLE=0
: > "$T/log"
out=$("$CTL" update 2>&1); rc=$?
assert_eq 0 "$rc" "successful update exits 0"
assert_not_contains "$out" "unbound" "no unbound-variable error after update"
: > "$T/log"
out=$(STUB_BUILD_RC=1 "$CTL" update 2>&1); rc=$?
assert_eq 1 "$rc" "failed build makes update fail"
assert_contains "$(cat "$T/log")" "start whatsapp-mcp.service" "failed build restarts the daemon"

# R21: status prints all sections even when everything is down
out=$("$CTL" status 2>&1)
for s in "whatsapp-mcp.service" "whisper-server.service" "readyz" "connection_state" "store size" "free disk"; do
  assert_contains "$out" "$s" "status shows $s"
done
finish
