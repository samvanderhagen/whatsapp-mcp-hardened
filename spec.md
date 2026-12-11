# Spec: WhatsApp MCP server

Status: accepted v3 (2026-12-11)
History: v1 (`lharries` base) accepted 2026-12-11 · v2 (Sealjay base, office hours) ·
v3 (engineering review fixes; dedicated folder + sandbox chosen by the owner 2026-12-11)
Intent: `intent.md` (accepted 2026-12-11)
Design: `~/.gstack/projects/whatsapp-mcp/samuel-no-branch-design-20261211-140414.md` (approved)
Base: `https://github.com/Sealjay/mcp-whatsapp` @ `0623f3b0949d2b13a1c3bfa099b3c8008d002a55`
(MIT, 2026-12-06; `whatsmeow` `v0.0.0-20261130145216`). Used as-is, configured only.

## Why this base
`lharries/whatsapp-mcp` (v1 base) had an unauthenticated HTTP API on all interfaces, path
traversal in downloads, unrestricted file sends, world-readable storage, a 2025-03
`whatsmeow`, and no commit since 2025-07-13. `Sealjay/mcp-whatsapp` is its maintained MIT
fork, a single Go binary that fixes all of those. Configure-as-is was chosen over a thin
fork (rebase on every update) and over fixing `lharries` (all fixes and upkeep ours).

## Threat model
Incoming WhatsApp content (messages, names, captions, transcripts, files) is written by
third parties and may contain instructions aimed at Claude. The defences must hold even if
Claude follows such instructions, so they cannot rely on the model's judgement alone:
1. **No silent sends:** every send needs a human approval that a prompt cannot skip.
2. **No secret access:** Claude's tools cannot read the token, the session keys or the
   message DB directly, so they cannot talk to the server around the MCP permissions.
3. **No smuggled files:** Claude cannot place files in the outbox; only the owner can.
Accepted residual risks are listed under Concerns.

## Scope
- Client: Claude Code only, and only in the dedicated folder `~/WhatsApp-Claude/`.
  The server is not registered anywhere else (no user scope, no other clients).
- Out of scope: Business API, multiple accounts, remote access, any paid service.

## Requirements
Each requirement has a check under **Proof** in `plan.md`. "(manual)" marks checks a
person must do on the phone.

### Connection and storage
- **R1** Pairing: with `whatsapp-mcp.service` stopped, run
  `whatsapp-mcp -store <store> login -full-history` and scan the QR; then start the unit
  **immediately**, with the phone online, because the history sync continues after
  `login` exits (README "Full history at pairing"). After a restart the unit reconnects
  without a new QR. `-full-history` only works on a new pairing.
- **R1a** Re-pair procedure (after a phone-side logout, `logged_out` state): stop the unit,
  remove the old linked device on the phone (manual), run R1 again. `/pair` in a browser is
  not used (it needs the bearer header).
- **R2** Data in `~/.local/share/whatsapp-mcp/` (`0700`): `store/`, `secrets.env`, `bin/`
  (current and previous binary), `backup/`, `whisper/`. Both units set `UMask=0077`, so every
  file the processes create (including SQLite `-wal`/`-shm`) is `0600`. Nothing lives in
  the project folder.
- **R3** Built from the pinned upstream commit; changed only through R22.

### Server access
- **R4** `ExecStart=<bin>/whatsapp-mcp -store <store> serve -addr 127.0.0.1:8765 -allow-remote`
  with the address hard-coded; `WHATSAPP_MCP_ADDR` is never set. The server listens only on
  `127.0.0.1:8765`. Upstream rejects requests whose `Host` is not the loopback address and
  port, or whose `Origin` does not match (`internal/daemon/server.go:296-319`), which blocks
  browser DNS rebinding and CSRF.
- **R5** `/mcp` and `/pair/*` require a bearer token (`-allow-remote` with
  `WHATSAPP_MCP_TOKEN` switches on auth; with a loopback `-addr` the bind stays loopback,
  `cmd/whatsapp-mcp/serve.go:74-89`). `/healthz` and `/readyz` stay open (return only
  ok/ready). Token: `openssl rand -hex 32`, created once, stored only in `secrets.env`
  (`0600`), loaded with `EnvironmentFile=`.
- **R5a** Claude Code gets the header from a `headersHelper` script
  (`~/.local/share/whatsapp-mcp/bin/token-header`) that reads `secrets.env`. Registration:
  from `~/WhatsApp-Claude/`, `claude mcp add-json --scope local whatsapp
  '{"type":"http","url":"http://127.0.0.1:8765/mcp","headersHelper":"<path>"}'`.
  The token is never in `~/.claude.json` or in Claude Code's environment.

### Dedicated folder and permissions (threat model 1–3)
- **R6** `~/WhatsApp-Claude/.claude/settings.json` sets `permissions.defaultMode: "default"`
  and `permissions.disableBypassPermissionsMode: "disable"`.
- **R7** Explicit tool lists, each name as `mcp__whatsapp__<tool>`, no wildcard in `allow`:
  - **allow (11):** `search_contacts`, `list_messages`, `list_chats`, `get_chat`,
    `get_message_context`, `get_poll_results`, `list_groups`, `get_group_info`,
    `get_status`, `pairing_status`, `transcribe_audio`.
  - **ask (6), listed in `permissions.ask`:** `send_message`, `send_file`,
    `send_audio_message`, `send_reply`, `request_sync`, `download_media`.
  - **deny (26):** `send_poll`, `send_poll_vote`, `send_contact_card`, `mark_read`,
    `mark_chat_read`, `send_reaction`, `edit_message`, `delete_message`, `send_typing`,
    `create_group`, `leave_group`, `update_group_participants`, `set_group_name`,
    `set_group_topic`, `set_group_announce`, `set_group_locked`, `get_group_invite_link`,
    `join_group_with_link`, `get_blocklist`, `block_contact`, `unblock_contact`,
    `send_presence`, `get_privacy_settings`, `set_privacy_setting`, `set_status_message`,
    `is_on_whatsapp`.
  - **deny `ReadMcpResourceTool`:** the `whatsapp://media/...` resource downloads media
    outside the tool permissions and the R9 hook (`internal/mcp/resources.go:33-67`).
- **R8** Backstop hook: a `PreToolUse` hook for the 6 ask tools returns
  `permissionDecision: "ask"`, so the prompt appears even if the session is switched to
  auto mode. Its prompt for `send_file`/`send_audio_message` shows the file's size, type
  and modification time.
- **R9** A `PostToolUse` hook on `mcp__whatsapp__.*` marks every result as third-party
  content to treat as data (via `additionalContext`, or by wrapping the result with
  `updatedMCPToolOutput` if supported for MCP tools). If neither works, R9 moves to a thin
  fork. Upstream marks transcripts as untrusted only in the tool description
  (`internal/mcp/tools_transcribe.go:26`), not per result.
- **R10** Sandbox for Bash in that folder (`sandbox.enabled: true`, bubblewrap is
  installed): `filesystem.denyRead` for `~/.local/share/whatsapp-mcp/` (token, store,
  helper); `filesystem.denyWrite` for `~/WhatsApp-outbox/`; network rules that block
  `127.0.0.1:8765` and `127.0.0.1:8178` from sandboxed commands. Plus permission denies
  for `Read`/`Edit` on the data dir and `Write`/`Edit` on the outbox (built-in tools).
  If the sandbox cannot block loopback on this machine, that gap is recorded under
  Concerns and every Bash command in the folder must prompt (no Bash allow rules there).
- **R10a** `whatsapp-mcp-ctl check-tools` compares the server's live `tools/list` and
  `resources/templates/list` with R7 and fails on any tool or resource template that is
  not listed.

### Sending
- **R11** File sends only from `~/WhatsApp-outbox` (`WHATSAPP_MCP_MEDIA_ROOT`, created by
  the install script as `0700` before first start); paths and symlinks resolving outside
  are refused (`internal/security/paths.go:18-40`). Only the owner puts files there.
- **R12** Send tools take one recipient; multi-party tools are denied (R7).

### Reading and media
- **R13** Full history from the phone is imported; complete when `list_messages` returns
  messages older than the pairing date and the count stops growing for 10 minutes.
- **R14** Groups are stored and queryable.
- **R15** Downloads are cached at
  `<store>/<chat_jid with ":" replaced by "_">/<hex(message_id)>/<safe filename>`
  (`internal/client/download.go:288-297`), `0600`. `transcribe_audio` also downloads the
  audio it transcribes (`internal/client/transcribe.go:62`); it stays allowed because it
  writes only to that cache.

### Transcription
- **R16** `whisper-server` (from `whisper.cpp`, built in `~/.local/share/whatsapp-mcp/whisper/`)
  runs as a user unit with `WorkingDirectory` set to that folder:
  `--host 127.0.0.1 --port 8178 -m <absolute path>/ggml-small.bin -l pt --convert
  --inference-path /v1/audio/transcriptions`, `StandardOutput=null`. Sealjay uses it through
  `WHATSAPP_MCP_TRANSCRIBE_URL=http://127.0.0.1:8178` and
  `WHATSAPP_MCP_TRANSCRIBE_LANGUAGE=pt`. Sealjay requests `response_format=verbose_json` and
  reads `text` (`internal/transcribe/transcribe.go:150`); the first build test confirms
  the reply parses. If it does not, `faster-whisper-server` (local, free) replaces it.
- **R17** Transcripts are cached; a second request returns `cached: true`.
- **R18** With the whisper unit down, `transcribe_audio` fails with an error, other tools
  keep working, and `whatsapp-mcp-ctl status` names the unit that is down.

### Operation
- **R19** Two `systemd --user` units, `Restart=on-failure`, `UMask=0077`; no sudo.
- **R20** Logs never contain message text, the token or session keys; phone numbers at most
  as their last 5 digits (upstream masking). Debug logging off.
- **R21** `whatsapp-mcp-ctl status` shows: both units' state, `whatsapp-mcp healthcheck`
  (`/readyz`), `connection_state` from `get_status`, disk use of the store and the media
  cache, and free disk space. A `logged_out` or `temporary_ban` state is reported as an error
  even though the unit stays `active` (the daemon keeps running and waits to re-pair,
  `internal/daemon/server.go:228-233`).
- **R22** Update procedure. Trigger: `connection_state` is `client_outdated`,
  `connect_failure` or `keepalive_timeout` repeatedly (`internal/client/connection_status.go:27-48`),
  or monthly. Steps: read the upstream diff since the pin; stop the unit; copy the store to
  `backup/<date>/` and keep the current binary as `bin/whatsapp-mcp.prev`; build and start;
  run `check-tools` and the Proof checks; the owner approves the new pin. Rollback: stop,
  restore binary and store from backup, start. Schema migrations are forward-only
  (`internal/store/store.go:139`), so rollback always restores the store too.
  **`temporary_ban` is a hard stop:** stop the unit and do not reconnect until the owner
  decides.
- **R23** `whatsapp-mcp-ctl unlink` asks for confirmation; stops and disables both units;
  deletes the data dir, unit files, hooks and helper; removes the registration and
  `~/WhatsApp-Claude/.claude/`; asks separately about `~/WhatsApp-outbox`; prints anything
  left; tells the owner to remove the linked device on the phone (manual).

## Failure modes
| Failure | Detection | Handling |
|---|---|---|
| Phone logs the device out | `connection_state: logged_out` (R21) | R1a re-pair |
| Temporary ban | `temporary_ban` | R22 hard stop |
| Protocol outdated | `client_outdated` | R22 update |
| `login` run while the unit is up | store lock error | stop the unit first (R1) |
| Ownership unverified after an update (MCP returns 503) | `status`, 503 from `/mcp` | rollback (R22) |
| Disk full / store growth | `status` disk lines | owner prunes media cache |
| Whisper crash loop | unit `failed` after restarts | `status`; R18 |
| `headersHelper` fails | `claude mcp list` shows the server failing | check `secrets.env`, helper path |
| Linked-device limit reached on the phone | `login` fails | remove an old device (manual) |

## Security checklist (app-security policy)
| Item | How it's handled |
|---|---|
| Secrets | Token and session keys only in the `0600` data dir; unreadable to Claude's tools and sandboxed Bash; never in env, git or logs (R2, R5, R5a, R10, R20). |
| Auth | Loopback bind, bearer token, Host/Origin checks (R4, R5). |
| Input | Server-side outbox allow-list with symlink resolution (R11); safe download names (R15). |
| Personal data | Local only; no telemetry; delete command (R23). |
| Dependencies | Pinned commit; `govulncheck` before go-live and at each update (R22). |
| Prompt injection | Threat model 1–3: ask tools + hook backstop (R7, R8), untrusted marking (R9), sandbox and denies (R10), owner-only outbox (R11), tool/resource inventory check (R10a). |

## Concerns (flagged, not decided)
1. **Ban risk** from the unofficial protocol; the full history import adds visibility.
2. **History depth** is decided by the phone; old media may need a re-upload by the phone.
3. **Untested Claude Code behaviour**, each tested first in the build with a fallback:
   `headersHelper` via `add-json` (R5a), `PostToolUse` marking of MCP results (R9),
   `PreToolUse` `ask` overriding auto mode (R8), sandbox blocking loopback (R10).
4. **Whisper server has no auth:** any local process of this user can use it. Accepted
   (single-user machine; it only transcribes).
5. **Upstream trust:** third-party code with access to the account; mitigated by pinning,
   reading diffs and `govulncheck`.
6. **Other people's data** read by Claude goes to Anthropic as part of the conversation.
