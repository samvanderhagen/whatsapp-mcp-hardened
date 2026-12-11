# Intent: WhatsApp MCP server

Status: accepted (2026-12-11)

## Problem
I want Claude (Claude Code and other MCP clients) to work with my personal WhatsApp:
find what people said, summarize chats, and send replies and files without me
switching to the phone.

## Desired outcome
A local MCP server, linked to my personal number like WhatsApp Web (QR code), that lets
Claude:
- list chats and contacts, read and search message history;
- send text messages;
- download received media (photos, audio, documents) and send files.

## Affected users / systems
- Me only, on this Arch Linux machine.
- My WhatsApp account (linked device) and Claude Code (`~/.claude` MCP config).

## Constraints
- **Unofficial connection** (multi-device protocol, e.g. `whatsmeow` in Go). This breaks
  WhatsApp's terms of service; the number can be banned. Accepted risk, chosen by me.
- Runs locally only; the session and message database stay on disk with `0600`
  permissions and never leave the machine or enter git.
- Every send (text or file) needs my explicit confirmation in the client; no bulk or
  automatic sending.
- Incoming messages are untrusted text: the server returns them as data, and they must
  never be able to trigger sends on their own (prompt injection).
- Go is already installed; no sudo needed.

## Decisions (answered 2026-12-11)
1. ~~Start from `lharries/whatsapp-mcp`~~ → revised 2026-12-11 (office hours): use its
   maintained MIT fork `Sealjay/mcp-whatsapp`, pinned and configured as-is (see `spec.md` v2).
2. Import the old history the phone offers at linking time.
3. Group chats included.
4. Transcribe voice notes locally with `whisper.cpp` (free, offline; no paid API).
