#!/usr/bin/env python3
"""PreToolUse hook (spec R8): force a human prompt for WhatsApp write/download tools.

The prompt appears even when the session runs in auto or acceptEdits mode. For file
sends it shows what is about to leave the machine (size, type, mtime, never contents)
and denies paths outside the outbox before the server sees them.
"""
import json
import os
import subprocess
import sys
import time

ASK = {"send_message", "send_file", "send_audio_message", "send_reply",
       "request_sync", "download_media"}
FILE_TOOLS = {"send_file", "send_audio_message"}


def decide(decision, reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": decision,
        "permissionDecisionReason": reason,
    }}))


def describe_file(path, outbox):
    real = os.path.realpath(path)
    root = os.path.realpath(outbox)
    if os.path.commonpath([real, root]) != root or not os.path.isfile(real):
        return None, f"WhatsApp: {path} is not a regular file inside {outbox}; only files the owner put there can be sent"
    st = os.stat(real)
    try:
        mime = subprocess.run(["file", "-b", "--mime-type", real], capture_output=True,
                              text=True, check=False, timeout=10).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        mime = "unknown type"
    mtime = time.strftime("%Y-%m-%d %H:%M", time.localtime(st.st_mtime))
    return f"{os.path.basename(real)}, {st.st_size} bytes, {mime or 'unknown type'}, modified {mtime}", None


def main():
    try:
        data = json.load(sys.stdin)
    except ValueError:
        decide("ask", "WhatsApp: hook could not parse the request; confirm manually")
        return
    tool = str(data.get("tool_name", ""))
    if not tool.startswith("mcp__whatsapp__"):
        return
    name = tool.split("__")[-1]
    if name not in ASK:
        return
    args = data.get("tool_input") or {}
    target = args.get("recipient") or args.get("chat_jid") or "?"
    parts = [f"WhatsApp {name} -> {target}"]
    if name in FILE_TOOLS:
        path = args.get("media_path")
        if not path:
            decide("deny", "WhatsApp: no media_path given")
            return
        # the installer passes the configured outbox as argv[1]; env/default are fallbacks
        outbox = (sys.argv[1] if len(sys.argv) > 1 else
                  os.environ.get("WMCP_OUTBOX", os.path.expanduser("~/WhatsApp-outbox")))
        info, error = describe_file(path, outbox)
        if error:
            decide("deny", error)
            return
        parts.append(f"file: {info}")
    # every argument is shown in full, so nothing that changes what is sent or written
    # can hide from the prompt (target and media_path are already described above)
    labels = {"message": "text", "body": "text", "output_path": "also writes to",
              "view_once": "sent as view_once", "mark_chat_read": "also marks the chat as read (mark_chat_read)"}
    for key in sorted(args):
        value = args[key]
        if key in ("recipient", "chat_jid", "media_path") or value in (None, "", False):
            continue
        if value is True:
            parts.append(labels.get(key, key))
        else:
            parts.append(f"{labels.get(key, key)}: {value}")
    decide("ask", " | ".join(parts))


if __name__ == "__main__":
    main()
