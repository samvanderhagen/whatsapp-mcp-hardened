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
finish
