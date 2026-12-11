#!/usr/bin/env bash
# shellcheck disable=SC2016  # the grep patterns in this file are literal source text
# review2 #3 and #6: proof.sh keeps transcripts private and the token off command lines.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
P="$ROOT/tests/proof.sh"
assert_contains "$(head -20 "$P")" "umask 077" "proof.sh runs under umask 077"
assert_eq 0 "$(grep -c 'chmod 755 "$T"' "$P")" "the private temp dir is never opened up"
assert_eq 0 "$(grep -cE '(-H "\$auth"|grep -c "\$\(token\)"|auth="Authorization)' "$P")" "token never passed in argv"
finish
