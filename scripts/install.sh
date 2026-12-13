#!/usr/bin/env bash
# Installer for the WhatsApp MCP setup described in spec.md v3. No sudo.
#
#   install.sh render <dir>   render units + settings into <dir> (used by tests)
#   install.sh setup          build pinned upstream + whisper, create dirs/token,
#                             install hooks/helper/units/settings, start whisper only
#   install.sh register       register the MCP server in ~/WhatsApp-Claude (local scope)
#   install.sh register-codex register the same server in ~/WhatsApp-Codex (project scope)
#   install.sh init-dirs      create the data dir, outbox and token only
#   install.sh fetch-model U S D  download U to D only if its sha256 is S
#   install.sh build-upstream rebuild whatsapp-mcp at the UPSTREAM pin (keeps .prev)
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
DATA="${WMCP_DATA:-$HOME/.local/share/whatsapp-mcp}"
OUTBOX="${WMCP_OUTBOX:-$HOME/WhatsApp-outbox}"
FOLDER="${WMCP_FOLDER:-$HOME/WhatsApp-Claude}"
CODEX_FOLDER="${WMCP_CODEX_FOLDER:-$HOME/WhatsApp-Codex}"
UNITS="$HOME/.config/systemd/user"
# shellcheck source=/dev/null
source "$REPO/UPSTREAM"
: "${whatsapp_mcp_repo:?}" "${whatsapp_mcp_commit:?}" "${whisper_repo:?}" "${whisper_tag:?}" \
  "${whisper_commit:?}" "${whisper_model_url:?}" "${whisper_model_sha256:?}"

log() { printf '[install] %s\n' "$*"; }

render() { # <outdir>
  local out="$1"
  mkdir -p "$out"
  for unit in whatsapp-mcp.service whisper-server.service; do
    sed -e "s|{{DATA}}|$DATA|g" -e "s|{{OUTBOX}}|$OUTBOX|g" \
      "$REPO/templates/$unit" > "$out/$unit"
  done
  python3 -I "$REPO/scripts/render_settings.py" "$REPO/templates" "$DATA" "$OUTBOX" "$out/settings.json"
}

make_dirs() {
  umask 077
  mkdir -p "$DATA"/{bin,store,backup,whisper,hooks} "$OUTBOX"
  chmod 700 "$DATA" "$DATA"/{bin,store,backup,whisper,hooks} "$OUTBOX"
  if [[ ! -f "$DATA/secrets.env" ]]; then
    local tok
    tok=$(openssl rand -hex 32) || { log "openssl rand failed; no token written"; exit 1; }
    [[ "$tok" =~ ^[0-9a-f]{64}$ ]] || { log "openssl gave an invalid token; no token written"; exit 1; }
    printf 'WHATSAPP_MCP_TOKEN=%s\n' "$tok" > "$DATA/secrets.env.tmp"
    mv "$DATA/secrets.env.tmp" "$DATA/secrets.env"
    log "created token in $DATA/secrets.env"
  fi
  chmod 600 "$DATA/secrets.env"
}

build_upstream() {
  local src="$REPO/upstream"
  [[ -d "$src/.git" ]] || git clone -q "$whatsapp_mcp_repo" "$src"
  git -C "$src" fetch -q origin
  git -C "$src" checkout -q -f "$whatsapp_mcp_commit"
  [[ "$(git -C "$src" rev-parse HEAD)" == "$whatsapp_mcp_commit" ]] || { log "upstream pin mismatch"; exit 1; }
  local dep
  for dep in ${go_dep_overrides:-}; do
    log "dependency override: $dep"
    (cd "$src" && go get "$dep" && go mod tidy)
  done
  log "building whatsapp-mcp @ ${whatsapp_mcp_commit:0:12}"
  (cd "$src" && CGO_ENABLED=1 go build -o "$DATA/bin/whatsapp-mcp.new" ./cmd/whatsapp-mcp)
  if [[ -f "$DATA/bin/whatsapp-mcp" ]]; then mv "$DATA/bin/whatsapp-mcp" "$DATA/bin/whatsapp-mcp.prev"; fi
  mv "$DATA/bin/whatsapp-mcp.new" "$DATA/bin/whatsapp-mcp"
  chmod 700 "$DATA/bin/whatsapp-mcp"  # go build ignores the caller's umask for the mode it sets (R2)
}

build_whisper() {
  local src="$DATA/whisper/src" model="$DATA/whisper/ggml-small.bin"
  if [[ ! -x "$DATA/whisper/whisper-server" ]]; then
    [[ -d "$src/.git" ]] || git clone -q --branch "$whisper_tag" --depth 1 "$whisper_repo" "$src"
    [[ "$(git -C "$src" rev-parse HEAD)" == "$whisper_commit" ]] || { log "whisper pin mismatch"; exit 1; }
    log "building whisper-server $whisper_tag (static)"
    cmake -S "$src" -B "$src/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DWHISPER_BUILD_EXAMPLES=ON > "$DATA/whisper/cmake.log" 2>&1
    cmake --build "$src/build" -j"$(nproc)" --target whisper-server > "$DATA/whisper/build.log" 2>&1
    install -m 700 "$src/build/bin/whisper-server" "$DATA/whisper/whisper-server"
    chmod -R go-rwx "$src"  # cmake writes some files 0644 regardless of umask (R2)
  fi
  if [[ ! -f "$model" ]]; then fetch_model "$whisper_model_url" "$whisper_model_sha256" "$model"; fi
  echo "$whisper_model_sha256  $model" | sha256sum -c --quiet || { log "model checksum mismatch; delete $model and rerun"; exit 1; }
}

fetch_model() { # <url> <sha256> <dest>: verify before moving into place
  local url="$1" sha="$2" dest="$3"
  mkdir -p "$(dirname "$dest")"
  log "downloading $(basename "$dest")"
  curl -fsSL -o "$dest.part" "$url" || { rm -f "$dest.part"; log "download failed"; exit 1; }
  if ! echo "$sha  $dest.part" | sha256sum -c --quiet >/dev/null 2>&1; then
    rm -f "$dest.part"; log "model checksum mismatch; nothing installed"; exit 1
  fi
  mv "$dest.part" "$dest"
}

install_files() {
  install -m 700 "$REPO/hooks/pre-ask.py" "$REPO/hooks/post-untrusted.py" "$DATA/hooks/"
  install -m 700 "$REPO/scripts/token-header" "$REPO/scripts/mcp_call.py" "$DATA/bin/"
  local tmp; tmp=$(mktemp -d)
  render "$tmp"
  mkdir -p "$UNITS" "$FOLDER/.claude"
  install -m 644 "$tmp/whatsapp-mcp.service" "$tmp/whisper-server.service" "$UNITS/"
  install -m 600 "$tmp/settings.json" "$FOLDER/.claude/settings.json"
  rm -r "$tmp"
  systemctl --user daemon-reload
}

setup() {
  make_dirs
  build_upstream
  build_whisper
  install_files
  systemctl --user enable --now whisper-server.service
  log "done. whatsapp-mcp is installed but not started: pair with scripts/whatsapp-mcp-ctl pair"
}

register() {
  cd "$FOLDER"
  claude mcp remove --scope local whatsapp >/dev/null 2>&1 || true
  claude mcp add-json --scope local whatsapp \
    "{\"type\":\"http\",\"url\":\"http://127.0.0.1:8765/mcp\",\"headersHelper\":\"$DATA/bin/token-header\"}"
  log "registered in $FOLDER (open claude there once and accept the trust dialog)"
}

register_codex() {
  if [[ ! -x "$DATA/bin/token-header" || ! -f "$DATA/hooks/post-untrusted.py" ]]; then
    log "run scripts/install.sh setup before registering Codex"
    exit 1
  fi
  python3 -I "$REPO/scripts/register_codex.py" "$REPO/templates" "$DATA" "$OUTBOX" "$CODEX_FOLDER"
  log "registered in $CODEX_FOLDER (open codex there, trust the project, then review the hook with /hooks)"
}

case "${1:-}" in
  render) render "${2:?usage: install.sh render <dir>}" ;;
  build-upstream) build_upstream ;;
  init-dirs) make_dirs ;;
  fetch-model) fetch_model "${2:?url}" "${3:?sha256}" "${4:?dest}" ;;
  setup) setup ;;
  register) register ;;
  register-codex) register_codex ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac
