#!/usr/bin/env bash
# R5a: token-header prints the Authorization header and refuses unsafe secrets files.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
umask 077
printf 'WHATSAPP_MCP_TOKEN=abc123\n' > "$T/secrets.env"

out=$(WMCP_DATA="$T" "$ROOT/scripts/token-header")
assert_eq "Bearer abc123" "$(json_get "$out" 'd["Authorization"]')" "prints bearer header"

chmod 644 "$T/secrets.env"
WMCP_DATA="$T" "$ROOT/scripts/token-header" >/dev/null 2>&1
assert_eq 1 $? "refuses a group/world-readable secrets.env"

rm "$T/secrets.env"
err=$(WMCP_DATA="$T" "$ROOT/scripts/token-header" 2>&1 >/dev/null)
assert_contains "$err" "secrets.env" "explains a missing secrets.env"

printf 'OTHER=1\n' > "$T/secrets.env"
WMCP_DATA="$T" "$ROOT/scripts/token-header" >/dev/null 2>&1
assert_eq 1 $? "fails when the token line is absent"
finish
