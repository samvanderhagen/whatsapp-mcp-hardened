# whatsapp-mcp (personal setup)

Configures the pinned upstream `Sealjay/mcp-whatsapp` (see `UPSTREAM`) plus local
`whisper.cpp` for one user, usable only from `~/WhatsApp-Claude/`. We never modify
upstream code; our code is shell/python scripts, templates and tests.
Artifacts: `intent.md` → `spec.md` (v3, requirements R1–R23) → `plan.md` (steps, Proof).

## Commands
- `bash tests/run.sh` — offline tests + shellcheck. Healthy: every line `ok`, last line
  `RESULT: PASS` (110 checks today).
- `scripts/install.sh setup` — build pinned upstream + whisper, create dirs/token, install
  units/settings/hooks, start whisper only. `install.sh register` — MCP registration.
- `scripts/whatsapp-mcp-ctl status|check-tools|pair|update [--dry-run]|rollback|unlink [--dry-run]`.
  Healthy `status`: both units `active`, `readyz: ready`, `connection_state: connected`.
  Healthy `check-tools`: `check-tools: OK, 43 tools (11 allow / 6 ask / 26 deny), 1 resource template(s)`.
- `bash tests/proof.sh [--skip-claude]` — live checks against the paired install; never prints
  message content. Healthy: no `FAIL` lines. It restarts the daemon and stops whisper briefly.

## Layout
`scripts/` (install, ctl, token-header, mcp_call.py, check_tools.py, render_settings.py),
`hooks/` (pre-ask.py R8, post-untrusted.py R9), `templates/` (units, tool lists),
`tests/` (test_*.sh, fixtures from the live pinned server). Installed state lives in
`~/.local/share/whatsapp-mcp/` (0700), never in this repo.

## Re-pair (R1a)
Phone logged the device out (`connection_state: logged_out`): remove the old linked device
on the phone, then `whatsapp-mcp-ctl pair` (it refuses while the daemon runs:
`systemctl --user stop whatsapp-mcp.service` first).

## Things Claude gets wrong
- Absolute paths in Claude Code permission rules need `//`: `Read(//home/samuel/...)`.
  A single `/` is relative to the settings file. `Write(...)` rules are ignored; use `Edit(...)`.
- Project `settings.json` and `headersHelper` do nothing until the folder's trust dialog
  is accepted interactively once.
- The global `-store` flag goes before the subcommand: `whatsapp-mcp -store DIR serve`.
- `-allow-remote` here only switches on token auth; the address stays `127.0.0.1:8765`.
  Never set `WHATSAPP_MCP_ADDR`.
- Connection states are `logged_out`, `client_outdated`, `temporary_ban`, … (underscores).
- No `jq` on this machine: use `python3 -I` for JSON.
- Do not edit generated files in `~/WhatsApp-Claude/.claude/`; change `templates/` and rerun setup.
- `claude -p --allowedTools "X" -- "prompt"`: without `--` the prompt is eaten as a tool name.
- `go build` and cmake ignore umask for some modes: chmod installed files explicitly.
