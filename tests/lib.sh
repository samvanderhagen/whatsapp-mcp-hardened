# shellcheck shell=bash
# Tiny assertion helpers shared by tests/test_*.sh.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROOT
FAILS=0

pass() { printf '  ok   %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1"; FAILS=$((FAILS + 1)); }

assert_eq() { # expected actual name
  if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3 (expected [$1], got [$2])"; fi
}
assert_contains() { # haystack needle name
  if [[ "$1" == *"$2"* ]]; then pass "$3"; else fail "$3 (missing [$2] in [$1])"; fi
}
assert_not_contains() { # haystack needle name
  if [[ "$1" != *"$2"* ]]; then pass "$3"; else fail "$3 (unexpected [$2])"; fi
}
json_get() { # json python-expression-on-d
  python3 -I -c "import json,sys; d=json.loads(sys.argv[1]); print($2)" "$1"
}
finish() { if ((FAILS)); then exit 1; fi; }
