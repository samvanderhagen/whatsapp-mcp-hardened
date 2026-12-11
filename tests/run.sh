#!/usr/bin/env bash
# Offline test runner: runs every tests/test_*.sh and shellcheck.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
status=0
for t in tests/test_*.sh; do
  echo "== $t"
  bash "$t" || status=1
done
echo "== shellcheck"
SC=$(command -v shellcheck || echo "$HOME/.local/share/nvim/mason/bin/shellcheck")
if "$SC" -x -P SCRIPTDIR:. tests/*.sh scripts/whatsapp-mcp-ctl scripts/install.sh scripts/token-header; then
  echo "  ok   shellcheck clean"
else
  status=1
fi
if ((status)); then echo "RESULT: FAIL"; else echo "RESULT: PASS"; fi
exit "$status"
