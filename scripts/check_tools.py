#!/usr/bin/env python3
"""Inventory check (spec R10a).

Usage: check_tools.py <tools_list.json> <resource_templates.json> <templates-dir>
Fails if a server tool is in none or more than one of tools.allow/ask/deny, if a listed
tool no longer exists, or if a resource template is not in resources.known.
"""
import json
import sys
from pathlib import Path


def read_list(path):
    return [line.strip() for line in Path(path).read_text().splitlines()
            if line.strip() and not line.startswith("#")]


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    tools = {t["name"] for t in json.loads(Path(sys.argv[1]).read_text())["tools"]}
    templates = {t["uriTemplate"] for t in
                 json.loads(Path(sys.argv[2]).read_text()).get("resourceTemplates", [])}
    tpl = Path(sys.argv[3])
    lists = {name: read_list(tpl / f"tools.{name}") for name in ("allow", "ask", "deny")}
    known_res = set(read_list(tpl / "resources.known"))

    problems = []
    seen = {}
    for name, items in lists.items():
        for tool in items:
            seen.setdefault(tool, []).append(name)
    for tool, where in sorted(seen.items()):
        if len(where) > 1:
            problems.append(f"{tool} is in more than one list: {', '.join(where)}")
        if tool not in tools:
            problems.append(f"{tool} is listed but the server no longer has it")
    for tool in sorted(tools - set(seen)):
        problems.append(f"unreviewed tool: {tool} (add it to tools.allow, tools.ask or tools.deny)")
    for res in sorted(templates - known_res):
        problems.append(f"unreviewed resource template: {res}")

    if problems:
        print("check-tools: FAIL", file=sys.stderr)
        for p in problems:
            print(f"  - {p}", file=sys.stderr)
        sys.exit(1)
    counts = " / ".join(f"{len(v)} {k}" for k, v in lists.items())
    print(f"check-tools: OK, {len(tools)} tools ({counts}), {len(templates)} resource template(s)")


if __name__ == "__main__":
    main()
