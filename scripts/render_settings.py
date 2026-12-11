#!/usr/bin/env python3
"""Render ~/WhatsApp-Claude/.claude/settings.json (spec R6-R10) from the tool lists.

Usage: render_settings.py <templates-dir> <data-dir> <outbox-dir> <out-file>
Absolute paths in permission rules use the `//` prefix (a single `/` is relative).
"""
import json
import shlex
import sys
from pathlib import Path


def tools(tpl, name):
    return [f"mcp__whatsapp__{t.strip()}" for t in (tpl / f"tools.{name}").read_text().splitlines()
            if t.strip() and not t.startswith("#")]


def main():
    tpl, data, outbox, out = Path(sys.argv[1]), sys.argv[2], sys.argv[3], Path(sys.argv[4])
    hooks = f"{data}/hooks"
    settings = {
        "permissions": {
            "defaultMode": "default",
            "disableBypassPermissionsMode": "disable",
            "allow": tools(tpl, "allow"),
            "ask": tools(tpl, "ask"),
            "deny": tools(tpl, "deny") + [
                "ReadMcpResourceTool",
                f"Read(/{data}/**)",
                f"Edit(/{data}/**)",
                f"Edit(/{outbox}/**)",
            ],
        },
        "sandbox": {
            "enabled": True,
            "autoAllowBashIfSandboxed": False,
            "allowUnsandboxedCommands": False,
        },
        "hooks": {
            "PreToolUse": [{"matcher": "mcp__whatsapp__.*", "hooks": [
                {"type": "command", "command": f"python3 -I {shlex.quote(hooks + '/pre-ask.py')} {shlex.quote(outbox)}"}]}],
            "PostToolUse": [{"matcher": "mcp__whatsapp__.*", "hooks": [
                {"type": "command", "command": f"python3 -I {hooks}/post-untrusted.py"}]}],
        },
    }
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(settings, indent=2) + "\n")


if __name__ == "__main__":
    main()
