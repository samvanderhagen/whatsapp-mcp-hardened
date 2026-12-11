# Plan: WhatsApp MCP (Sealjay, configured) — `plan.md`

Status: accepted (2026-12-11)

## Context
The owner wants Claude Code to read, search, transcribe and (with approval) send on their
personal WhatsApp. `intent.md` and `spec.md` v3 are accepted (in
`~/Projects/whatsapp-mcp/`). The design: run the upstream `Sealjay/mcp-whatsapp` pinned at
`0623f3b0949d2b13a1c3bfa099b3c8008d002a55` unmodified, plus local `whisper.cpp`, and make it
safe against prompt injection by confining its use to a dedicated folder
`~/WhatsApp-Claude/` with explicit permissions, two hooks and the Claude Code sandbox.
Our own code is only shell scripts, templates and tests. This plan is copied to
`~/Projects/whatsapp-mcp/plan.md` as the first build step.

## Environment facts (checked 2026-12-11)
Go 1.27.4 (needs ≥1.26), gcc/g++, cmake, ffmpeg, bwrap, socat, sqlite3, openssl, python3,
shellcheck (`~/.local/share/nvim/mason/bin/shellcheck`), Claude Code 2.1.345, 81 GB free.
Missing: `jq` (use `python3 -I` for JSON instead), `govulncheck` (install with
`go install golang.org/x/vuln/cmd/govulncheck@latest`, no sudo). Project folder is not a git
repo yet.

## Repo layout (new files, all in `~/Projects/whatsapp-mcp/`)
| Path | Purpose |
|---|---|
| `plan.md`, `CLAUDE.md` (<1 page: commands, healthy output, "things Claude gets wrong"), `.gitignore` (`upstream/`, `.gstack/`, `*.env`, `store/`) | artifacts |
| `UPSTREAM` | pinned repo URL + commit, whisper.cpp tag, model name + SHA-256 |
| `scripts/install.sh` | idempotent installer; subcommands below |
| `scripts/whatsapp-mcp-ctl` | `status`, `check-tools`, `pair`, `update`, `rollback`, `unlink` |
| `scripts/token-header` | headersHelper: reads `secrets.env`, prints `{"Authorization":"Bearer …"}` |
| `hooks/pre-ask.py` | PreToolUse for the 6 ask tools → `permissionDecision: "ask"` with file facts for sends (R8) |
| `hooks/post-untrusted.py` | PostToolUse on `mcp__whatsapp__.*` → untrusted note (R9) |
| `templates/whatsapp-mcp.service`, `templates/whisper-server.service` | user units (R4, R16, R19) |
| `templates/settings.json` | `~/WhatsApp-Claude/.claude/settings.json` (R6, R7, R8, R9, R10) |
| `templates/tools.allow|ask|deny`, `templates/resources.known` | inventories for `check-tools` (R10a) |
| `tests/run.sh` + `tests/*.sh` | offline tests (hooks, helper, check-tools, templates) |
| `tests/proof.sh` | live Proof checks against the running install |

Installed (outside the repo, created by `install.sh`): `~/.local/share/whatsapp-mcp/`
(`0700`: `bin/`, `store/`, `secrets.env`, `backup/`, `whisper/`, `hooks/`),
`~/.config/systemd/user/{whatsapp-mcp,whisper-server}.service`, `~/WhatsApp-Claude/.claude/`,
`~/WhatsApp-outbox/` (`0700`). Hooks and helper are installed into the data dir so the
sandbox `denyRead` covers them.

## Order of work
Each step ends with its checks green before the next starts.

**Step 0 — Repo and pin.** `git init` on a branch `build/initial` (ask before the first
commit), add artifacts, `UPSTREAM`. Clone upstream at the pin into `upstream/` (gitignored),
verify `git rev-parse HEAD` = pin.

**Step 1 — Spikes for the 4 untested behaviours (spec Concern 3), no WhatsApp account
needed.** Build upstream (`make` or `go build ./cmd/whatsapp-mcp` with CGO), run
`serve` unpaired against a throwaway store in the scratchpad on `127.0.0.1:8765` with a
throwaway token. In a throwaway folder with the template settings:
- S1 `claude mcp add-json --scope local … headersHelper` → `claude mcp list` connected;
  `~/.claude.json` contains no token. Fallback per spec R5a.
- S2 PostToolUse hook on `mcp__whatsapp__get_status`: does `additionalContext` (or
  `updatedMCPToolOutput`) reach the model? Check with a headless `claude -p` run asking the
  model to quote any note after the tool result. Fallback: thin fork for R9 (stop and ask
  the owner).
- S3 PreToolUse `ask` on `mcp__whatsapp__send_message` while the session is in auto mode
  (and acceptEdits): the prompt still appears (interactive check by the owner, ~1 min).
  Recipient is a dummy; the unpaired server refuses to send anyway.
- S4 Sandbox: from a sandboxed Bash in that folder, `cat` of the data dir, `curl` to
  `127.0.0.1:8765` and `localhost:8765`, python `urllib` to `127.1:8765`, and `touch` in
  the outbox are all blocked. If loopback can't be blocked: no Bash allow rules in that
  folder and record the gap (spec R10).
- S5 whisper: build `whisper.cpp` (pinned tag) with cmake into the scratchpad, convert its
  `samples/jfk.wav` to Ogg/Opus with ffmpeg, start `whisper-server` with the R16 flags and
  POST it the way Sealjay does (`internal/transcribe/transcribe.go:140-200`: multipart
  `file`, `model`, `language`, `response_format=verbose_json`); the JSON has `text`.
  Fallback: `faster-whisper-server`.
Results go into `plan.md` "Spike results"; any failed spike without its fallback working
stops the build and goes back to the owner.

**Step 2 — Offline pieces with tests first.** Write `tests/` before each script, confirm
they fail, then implement:
- `token-header`: prints valid JSON with the token; exits non-zero with a message if
  `secrets.env` is missing or not `0600`.
- `pre-ask.py`: for each ask tool returns `ask`; for `send_file`/`send_audio_message`
  includes size, `file` type and mtime of `media_path`; refuses (deny) paths outside
  `~/WhatsApp-outbox` early; never prints file contents.
- `post-untrusted.py`: emits the untrusted note for any `mcp__whatsapp__` tool.
- `check-tools`: given fixture `tools/list` / `resources/templates/list` JSON, passes on
  the pinned set (43 tools, 1 template) and fails naming any unknown tool/template.
- templates render with no leftover `{{…}}`; units contain `UMask=0077`,
  `-addr 127.0.0.1:8765`, no `WHATSAPP_MCP_ADDR`; settings has no `mcp__whatsapp__*` in
  allow, has `ReadMcpResourceTool` in deny, `disableBypassPermissionsMode: "disable"`.
- `shellcheck` clean on all shell scripts.

**Step 3 — Install (no pairing yet).** `install.sh setup`: create dirs `0700`, outbox
`0700`, generate token (`openssl rand -hex 32`) once into `secrets.env` `0600`, copy the
built binary and whisper build/model (verify model SHA-256), install hooks/helper, render
units and settings, `systemctl --user daemon-reload`, enable+start `whisper-server` only.
`govulncheck ./...` on upstream; report findings to the owner before continuing.

**Step 4 — Pair (owner present).** `whatsapp-mcp-ctl pair`: stops the unit, runs
`login -full-history` in the terminal (owner scans QR), then immediately enables and starts
`whatsapp-mcp.service`. Owner keeps the phone online until R13 completes.

**Step 5 — Register and lock down.** In `~/WhatsApp-Claude/`: `claude mcp add-json --scope
local …` with the helper; `check-tools` against the live server must pass.

**Step 6 — Proof run.** `tests/proof.sh` (below), plus the manual items; then the owner's
assignment: summary of one real group chat (by 2026-12-14).

**Step 7 — Review and PR.** `/review` (gstack) on the diff; a fresh-context verifier
subagent runs `tests/run.sh` and `tests/proof.sh` and reports without fixing. Push and PR
only after the owner says so (no remote exists yet; owner chooses where).

## Proof (spec requirement → check)
| Req | Check (in `tests/proof.sh` unless "manual") |
|---|---|
| R1 | `systemctl --user restart whatsapp-mcp`; within 60 s `get_status` connected, no QR |
| R1a | manual: documented in `CLAUDE.md`; dry run of `ctl pair` refuses while unit is running |
| R2 | `find ~/.local/share/whatsapp-mcp -perm /077` prints nothing (incl. `-wal`/`-shm`) |
| R3 | `upstream` HEAD = `UPSTREAM` pin; binary `version` matches |
| R4 | `ss -ltnp` shows only `127.0.0.1:8765`; POST with `Host: evil.com` → 403; `Origin: http://evil.com` → 403 |
| R5 | `/mcp` without token → 401, with token → 200; `/healthz` 200 |
| R5a | `grep -c <token> ~/.claude.json` = 0; `claude mcp list` (from the folder) connected |
| R6 | settings keys present (offline test) + `claude` in the folder starts in default mode (manual) |
| R7, R10a | `ctl check-tools` passes against the live server |
| R8 | manual: auto-mode send attempt prompts (S3 repeated on the real install) |
| R9 | headless `claude -p` in the folder calling `list_chats` shows the note |
| R10 | sandboxed Bash attempts from S4 repeated on the real install are blocked |
| R11 | `send_file` with `/etc/hostname` and with a symlink in the outbox to `~/.ssh` → refused |
| R12 | tool schemas for the 4 send tools have a single `recipient` string |
| R13 | oldest `list_messages` date < pairing date; count stable 10 min |
| R14 | `list_groups` non-empty; `list_messages` for one group returns data |
| R15 | one `download_media` (approved): path matches the R15 pattern, mode `0600` |
| R16 | transcribe one real voice note; `ss -ltnp` whisper only on `127.0.0.1:8178`; `ss -tnp` during it shows no non-loopback peer for whisper |
| R17 | second transcribe → `cached: true` |
| R18 | stop whisper unit → `transcribe_audio` errors, `list_chats` works, `ctl status` names the unit |
| R19 | both units `active`, `UMask=0077` in `systemctl --user show` |
| R20 | `journalctl --user -u whatsapp-mcp -u whisper-server` contains none of: the token, a full test phone number, a planted message text, a transcribed phrase |
| R21 | `ctl status` output has unit states, readyz, connection_state, disk lines |
| R22 | `ctl update --dry-run` makes a complete backup (store + binary) and never touches `.prev`; `ctl rollback` restores only a complete backup and keeps the live store until the copy succeeds |
| R23 | `ctl unlink --dry-run` lists every path/registration it would remove; manual: phone device removed |

Offline: `tests/run.sh` green and `shellcheck` clean. Healthy output of both is recorded in
`CLAUDE.md`.

## Risks and rejected options
- Spike failures (S1–S5) are the main risk; each has the fallback written in the spec,
  and a failed fallback stops the build for an owner decision.
- History sync may stall if the phone goes offline → `ctl status` shows message count
  growth; owner keeps the phone online during Step 4.
- Rejected: Docker image (extra daemon, root-owned volumes), user-scope registration
  (breaks the dedicated-folder isolation), `jq` dependency (needs sudo; python3 is present),
  bats (not installed; plain bash test runner is enough).

## Out of this plan
Pushing, choosing a git remote, and merging are the owner's. No sudo anywhere.

## Spike results (2026-12-11, against an unpaired upstream server in a scratch folder)
| Spike | Result | Notes |
|---|---|---|
| S1 headersHelper | pass | `claude mcp add-json --scope local` with `headersHelper` connects; token not in `~/.claude.json`. **The helper and the project `settings.json` only take effect after the folder's trust dialog is accepted** (owner does it once, interactively). |
| S2 PostToolUse note | pass | `additionalContext` from the hook reached the model after an MCP tool result. |
| S3 forced ask | pass | With the session in auto mode, the PreToolUse `ask` decision showed the prompt for `send_message` (owner checked, declined). |
| S4 sandbox | pass | Loopback `127.0.0.1:8765`/`:8178`, `localhost`, `127.1` all blocked by default. `Read`/`Edit` deny rules block plain commands and the sandbox blocks obfuscated ones (deny-listed file reads as missing; outbox mounted read-only). **Absolute paths in permission rules need a `//` prefix** (`Read(//home/...)`); a single `/` is relative. `Write(...)` rules are ignored; `Edit(...)` covers all writes. |
| S5 whisper | pass | whisper.cpp v1.9.6 (`96ec4d9823e9`) `whisper-server --host 127.0.0.1 --port 8178 --convert --inference-path /v1/audio/transcriptions` transcribed an Ogg/Opus sample sent as Sealjay sends it; `verbose_json` reply has `text`, `language`, `duration`, `segments`. ~12 s for an 11 s clip (includes first load). |
Also confirmed live: `/mcp` without token 401, wrong `Host` 403, with token 200, bind only on `127.0.0.1:8765`.

## Build notes (Step 3, 2026-12-11)
- `install.sh setup` done: whisper-server unit active on `127.0.0.1:8178` and transcribing;
  data dir and outbox `0700`, `secrets.env` and settings `0600`; whatsapp-mcp not started.
- `govulncheck` on the pin found GO-2026-7051 (`golang.org/x/net` v0.62.0, IDNA CPU use,
  reachable from media download). Owner chose to override the dependency at build time:
  `go_dep_overrides` in `UPSTREAM` → `x/net` v0.64.0; rescan shows 0 called
  vulnerabilities. Upstream code is otherwise unmodified.
- Upstream `go test ./...`: `TestMediaArchiveLiveAndHistoryPrivacy` failed once in 5 full
  runs (10 s timeout under parallel load); it passed alone and in 4 full runs, with and
  without the override. Treated as a timing flake in upstream, not caused by the override.

## Proof run (Step 6, 2026-12-11)
- Paired 18:04; `check-tools` OK on the live server; folder trust accepted by the owner.
- `bash tests/proof.sh`: all checks pass (R1–R5a, R7, R9–R21, R23). History: ~130.8k
  messages back to 2026-05-03, 148 groups.
- Found and fixed by the proof run: cmake leaves `0644` files in `whisper/src` and
  `go build` writes the binary `0755` regardless of umask → `install.sh` now chmods both (R2).
  Two test bugs fixed in `proof.sh` (transcript field is `transcript`; R18 must use an
  uncached voice note) and the `claude -p` prompt needs `--` after `--allowedTools`.
- Still manual: R8 forced prompt on the real install, R13 "count stable 10 min",
  R23 phone-side removal, owner assignment (group summary).

## Review fixes (Step 7, 2026-12-11)
`/review` on PR #1 found 6 important issues and 2 nits; each got a failing test first.
- ctl `update`: no leftover RETURN trap (spurious `tmp: unbound variable`); a failed build
  restarts the previous binary instead of leaving the daemon stopped.
- Backups are self-contained (`store/`, binary, `COMPLETE`), built under `.partial-*` and
  renamed when done, with nanosecond names (two backups in one second collided; found while
  testing). `rollback` uses the newest complete backup and keeps the live store aside until
  the copy succeeds. `update --dry-run` no longer overwrites `bin/whatsapp-mcp.prev`.
- `install.sh init-dirs`: the token is checked as 64 hex characters before writing; an
  openssl failure aborts with no `secrets.env`.
- `pre-ask.py` takes the outbox as its argument (rendered into settings), and shows caption,
  view_once, message id, output_path and the full message text.
- `status` no longer aborts when the MCP reply has no parsable state.
Offline: 110 checks + shellcheck pass. Live `tests/proof.sh` passes after reinstall.

## Second review fixes (2026-12-11)
A second `/code-review` found 5 important issues and 1 nit; each got a failing test first.
- `update --dry-run` takes no backup while the daemon runs (live SQLite copy could be
  inconsistent and become the rollback target).
- `pre-ask.py` shows every tool argument (quoted message on `send_reply`, `count`/`anchor`
  on `request_sync`, …), not a fixed list.
- `mcp_call.py` returns the SSE message whose id matches the request and errors cleanly
  when there is no result.
- `install.sh fetch-model` checks the sha256 on the `.part` file before moving it in place.
- `proof.sh` runs under `umask 077`, keeps the probe in its own dir, and passes the token
  only through 0600 files.
Offline: 125 checks + shellcheck pass. Live `tests/proof.sh` passes.
