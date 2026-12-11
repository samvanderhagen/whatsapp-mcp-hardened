#!/usr/bin/env bash
# R7 / R10a: the allow/ask/deny inventories cover exactly the server's tools and resources.
# shellcheck source=tests/lib.sh
source "$(dirname "$0")/lib.sh"
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
CHECK="$ROOT/scripts/check_tools.py"
F="$ROOT/tests/fixtures"

out=$(python3 -I "$CHECK" "$F/tools_list.json" "$F/resource_templates.json" "$ROOT/templates" 2>&1)
assert_eq 0 $? "pinned server inventory passes"
assert_contains "$out" "43 tools" "reports tool count"

wc_allow=$(grep -cv '^\s*$' "$ROOT/templates/tools.allow")
wc_ask=$(grep -cv '^\s*$' "$ROOT/templates/tools.ask")
wc_deny=$(grep -cv '^\s*$' "$ROOT/templates/tools.deny")
assert_eq "11 6 26" "$wc_allow $wc_ask $wc_deny" "list sizes match spec R7"

# an unknown tool fails and is named
python3 -I - "$F/tools_list.json" "$T/tools.json" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1])); d["tools"].append({"name": "wipe_account"}); json.dump(d, open(sys.argv[2], "w"))
EOF
out=$(python3 -I "$CHECK" "$T/tools.json" "$F/resource_templates.json" "$ROOT/templates" 2>&1)
assert_eq 1 $? "unknown tool fails"
assert_contains "$out" "wipe_account" "names the unknown tool"

# an unknown resource template fails
printf '{"resourceTemplates":[{"uriTemplate":"whatsapp://db/{x}"}]}' > "$T/res.json"
out=$(python3 -I "$CHECK" "$F/tools_list.json" "$T/res.json" "$ROOT/templates" 2>&1)
assert_eq 1 $? "unknown resource template fails"
assert_contains "$out" "whatsapp://db/{x}" "names the unknown template"

# a tool listed twice fails
cp -r "$ROOT/templates" "$T/tpl"; echo send_message >> "$T/tpl/tools.allow"
python3 -I "$CHECK" "$F/tools_list.json" "$F/resource_templates.json" "$T/tpl" >/dev/null 2>&1
assert_eq 1 $? "tool in two lists fails"
finish
