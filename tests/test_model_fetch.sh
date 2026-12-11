#!/usr/bin/env bash
# review2 #5: a bad model download is never put in place, so a re-run downloads again.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
printf 'good model' > "$T/good.bin"; printf '<html>error</html>' > "$T/bad.bin"
sha=$(sha256sum "$T/good.bin" | cut -d' ' -f1)
"$ROOT/scripts/install.sh" fetch-model "file://$T/bad.bin" "$sha" "$T/out/model.bin" >/dev/null 2>&1
assert_eq 1 $? "checksum mismatch fails"
left=$(find "$T/out" -type f 2>/dev/null | wc -l)
assert_eq 0 "$left" "nothing left behind after a bad download"
"$ROOT/scripts/install.sh" fetch-model "file://$T/good.bin" "$sha" "$T/out/model.bin" >/dev/null 2>&1
assert_eq 0 $? "good download succeeds on the re-run"
assert_eq "good model" "$(cat "$T/out/model.bin")" "model is in place"
finish
