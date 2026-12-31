# shellcheck shell=bash
# Shared helpers for bin/*. Source it; do not execute. Keep bash 3.2 compatible (macOS).

SANDBOX_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
PROJECT_DIR=$(dirname "$SANDBOX_DIR")
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}/devsandbox"
SECRETS_FILE="$CONFIG_HOME/secrets"
PASSTHROUGH_FILE="$CONFIG_HOME/passthrough.env"

info() { printf '%s\n' "$*" >&2; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

sha256_str() {
  if command -v sha256sum >/dev/null 2>&1; then printf %s "$1" | sha256sum | cut -c1-64
  else printf %s "$1" | shasum -a 256 | cut -c1-64; fi
}

# ------------------------------------------------------------------ configuration
load_config() {
  local f
  # User files assign unconditionally; sandbox.conf then fills in whatever is still unset.
  for f in "$CONFIG_HOME/config" "$SANDBOX_DIR/sandbox.local.conf" "$SANDBOX_DIR/sandbox.conf"; do
    # shellcheck disable=SC1090
    [ -f "$f" ] && . "$f"
  done
  case $PROJECT_MOUNT in rw-protect-git|rw|copy) ;; *) die "PROJECT_MOUNT must be rw-protect-git, rw or copy" ;; esac
  case $SECRETS_MODE in reverse|mitm|both) ;; *) die "SECRETS_MODE must be reverse, mitm or both" ;; esac
  return 0
}

# ------------------------------------------------------------------ engine / runtime
detect_engine() {
  if [ -n "${SANDBOX_ENGINE:-}" ]; then ENGINE=$SANDBOX_ENGINE
  elif command -v docker >/dev/null 2>&1; then ENGINE=docker
  elif command -v podman >/dev/null 2>&1; then ENGINE=podman
  else die "neither docker nor podman found"; fi

  if "$ENGINE" compose version >/dev/null 2>&1; then COMPOSE=("$ENGINE" compose)
  elif command -v podman-compose >/dev/null 2>&1 && [ "$ENGINE" = podman ]; then COMPOSE=(podman-compose)
  else die "$ENGINE compose (v2) is required"; fi
  "$ENGINE" info >/dev/null 2>&1 || die "cannot talk to $ENGINE; is the daemon running and are you allowed to use it?"
}

# Sets ENGINE_RUNTIMES (space separated names) and ENGINE_DEFAULT_RUNTIME.
list_runtimes() {
  ENGINE_RUNTIMES=""
  if [ "$ENGINE" = podman ]; then
    ENGINE_DEFAULT_RUNTIME=$(podman info --format '{{.Host.OCIRuntime.Name}}' 2>/dev/null || true)
    : "${ENGINE_DEFAULT_RUNTIME:=crun}"
    ENGINE_RUNTIMES="$ENGINE_DEFAULT_RUNTIME $(grep -hsEo '^[[:space:]]*(kata[A-Za-z0-9_-]*|runsc[A-Za-z0-9_-]*|gvisor)[[:space:]]*=' \
      /etc/containers/containers.conf /usr/share/containers/containers.conf "$HOME/.config/containers/containers.conf" 2>/dev/null \
      | sed 's/[[:space:]=]//g' | tr '\n' ' ')"
  else
    ENGINE_DEFAULT_RUNTIME=runc
    ENGINE_RUNTIMES=$("$ENGINE" info --format '{{range $k, $v := .Runtimes}}{{$k}} {{end}}' 2>/dev/null || true)
    : "${ENGINE_RUNTIMES:=runc}"
  fi
}

has_runtime() { case " $ENGINE_RUNTIMES " in *" $1 "*) return 0 ;; esac; return 1; }

# Chooses SANDBOX_RUNTIME for the dev container: kata, then gVisor, then the engine default.
detect_runtime() {
  list_runtimes
  : "${SIDECAR_RUNTIME:=$ENGINE_DEFAULT_RUNTIME}"
  RUNTIME_NOTE=""
  if [ -n "${RUNTIME_OVERRIDE:-}" ]; then
    SANDBOX_RUNTIME=$RUNTIME_OVERRIDE; RUNTIME_NOTE="forced by RUNTIME_OVERRIDE"; return 0
  fi
  local want n
  SANDBOX_RUNTIME=""
  if [ "$(uname -s)" != Linux ]; then
    SANDBOX_RUNTIME=$ENGINE_DEFAULT_RUNTIME
    RUNTIME_NOTE="non-Linux host: the engine's own VM is the isolation layer"; return 0
  fi
  for want in $RUNTIME_PREFERENCE; do
    case $want in
      kata)
        # Kata needs hardware virtualisation; skip it when /dev/kvm is unusable (e.g. nested VM).
        if ! { [ -r /dev/kvm ] && [ -w /dev/kvm ]; }; then
          for n in $ENGINE_RUNTIMES; do case $n in kata*|io.containerd.kata*) warn "kata is installed but /dev/kvm is not usable; skipping it" ;; esac; done
          continue
        fi
        for n in kata kata-runtime io.containerd.kata.v2 kata-qemu kata-clh kata-fc kata-dragonball; do
          has_runtime "$n" && { SANDBOX_RUNTIME=$n; RUNTIME_NOTE="kata (VM isolation)"; return 0; }
        done ;;
      runsc|gvisor)
        for n in runsc gvisor runsc-kvm runsc-ptrace; do
          has_runtime "$n" && { SANDBOX_RUNTIME=$n; RUNTIME_NOTE="gVisor (user-space kernel)"; return 0; }
        done ;;
      *) has_runtime "$want" && { SANDBOX_RUNTIME=$want; RUNTIME_NOTE="preferred runtime"; return 0; } ;;
    esac
  done
  SANDBOX_RUNTIME=$ENGINE_DEFAULT_RUNTIME
  RUNTIME_NOTE="WEAKER ISOLATION: no kata or gVisor available, using $SANDBOX_RUNTIME (shared host kernel)"
  warn "$RUNTIME_NOTE"
  return 0
}

# ------------------------------------------------------------------ naming / paths
setup_vars() {
  HASH=$(sha256_str "$PROJECT_DIR" | cut -c1-12)
  PROJECT="dsb-$HASH"
  SANDBOX_NET="${PROJECT}-sandbox"
  DEV_IMAGE="${PROJECT}-dev"
  RUN_DIR="${XDG_RUNTIME_DIR:-$HOME/.cache}/devsandbox/$HASH"
  DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/devsandbox/$HASH"
  HOST_UID=$(id -u)
  if [ "$HOST_UID" = 0 ]; then HOST_UID=1000; warn "running as root; dev user gets uid 1000, bind-mounted files may not be writable"; fi
}

dc() {
  "${COMPOSE[@]}" --project-directory "$SANDBOX_DIR" -f "$SANDBOX_DIR/compose.yaml" -p "$PROJECT" --profile '*' "$@"
}

# ------------------------------------------------------------------ generated .env
envline() { printf '%s="%s"\n' "$1" "$2"; }

# Uses globals set by setup_vars/detect_runtime/gen_* (missing ones fall back to safe defaults).
write_env() {
  local t
  t=$(mktemp "$SANDBOX_DIR/.env.XXXXXX") || die "cannot write $SANDBOX_DIR/.env"
  {
    echo "# generated by bin/prepare; do not edit"
    envline COMPOSE_PROJECT_NAME "$PROJECT"
    envline RUN_DIR "$RUN_DIR"
    envline SANDBOX_NET "$SANDBOX_NET"
    envline DEV_IMAGE "$DEV_IMAGE"
    envline SANDBOX_RUNTIME "${SANDBOX_RUNTIME:-runc}"
    envline SIDECAR_RUNTIME "${SIDECAR_RUNTIME:-runc}"
    envline HOST_UID "$HOST_UID"
    envline WITH_NODE "$WITH_NODE"
    envline WITH_CLAUDE "$WITH_CLAUDE"
    envline WITH_ZSH "$WITH_ZSH"
    if [ "$WITH_NODE" = 1 ]; then envline NODE_STAGE node-official; else envline NODE_STAGE node-none; fi
    envline PROJECT_SRC "${PROJECT_SRC:-$PROJECT_DIR}"
    envline SANDBOX_SRC "${SANDBOX_SRC:-$SANDBOX_DIR}"
    envline GIT_HOOKS_SRC "${GIT_HOOKS_SRC:-$RUN_DIR/empty}"
    envline GIT_HOOKS_TGT "${GIT_HOOKS_TGT:-/run/devsandbox/unused-hooks}"
    envline GIT_CONFIG_SRC "${GIT_CONFIG_SRC:-$RUN_DIR/empty}"
    envline GIT_CONFIG_TGT "${GIT_CONFIG_TGT:-/run/devsandbox/unused-config}"
    envline CLAUDE_STATE_SRC "${CLAUDE_STATE_SRC:-$RUN_DIR/claude-home}"
    envline PROXY_IP "${PROXY_IP:-127.0.0.1}"
    envline EGRESS_IP "${EGRESS_IP:-127.0.0.1}"
    envline MITM_IP "${MITM_IP:-127.0.0.1}"
  } > "$t"
  chmod 600 "$t"
  mv "$t" "$SANDBOX_DIR/.env"
}

mk_run_dir() {
  ( umask 077; mkdir -p "$RUN_DIR/ca" "$RUN_DIR/egress" "$RUN_DIR/empty" )
  chmod 700 "$RUN_DIR"
  [ -f "$SANDBOX_DIR/egress/allowlist.local.txt" ] || printf '# your extra allowed hosts, one per line\n' > "$SANDBOX_DIR/egress/allowlist.local.txt"
  [ -f "$RUN_DIR/egress/rules-hosts.txt" ] || : > "$RUN_DIR/egress/rules-hosts.txt"
  [ -f "$RUN_DIR/dev.env" ] || : > "$RUN_DIR/dev.env"
  [ -f "$RUN_DIR/passthrough.env" ] || : > "$RUN_DIR/passthrough.env"
  [ -f "$RUN_DIR/empty/.keep" ] || : > "$RUN_DIR/empty/.keep"
}

# ------------------------------------------------------------------ rules
rules_active() { grep -v '^[[:space:]]*#' "$SANDBOX_DIR/proxy/rules.conf" | awk 'NF >= 5'; }
rules_secret_names() { rules_active | awk '{print $3}' | sort -u; }

valid_secret_name() { case $1 in ''|[0-9]*|*[!A-Za-z0-9_]*) return 1 ;; esac; return 0; }

# ------------------------------------------------------------------ secret backends
file_private() { [ "$(ls -ld "$1" | cut -c5-10)" = "------" ]; }

keyring_available() { command -v secret-tool >/dev/null 2>&1 || { [ "$(uname -s)" = Darwin ] && command -v security >/dev/null 2>&1; }; }

keyring_get() {
  if command -v secret-tool >/dev/null 2>&1; then secret-tool lookup service devsandbox name "$1" 2>/dev/null || true
  elif [ "$(uname -s)" = Darwin ] && command -v security >/dev/null 2>&1; then security find-generic-password -s devsandbox -a "$1" -w 2>/dev/null || true
  fi
}

file_get() {
  [ -f "$SECRETS_FILE" ] || return 0
  file_private "$SECRETS_FILE" || { warn "$SECRETS_FILE is accessible by others; ignoring it (chmod 600)"; return 0; }
  awk -v k="$1" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$SECRETS_FILE"
}

# Prints the secret (no trailing newline) from the first backend that has it.
secret_get() {
  local b v
  for b in $SECRET_BACKENDS; do
    case $b in keyring) v=$(keyring_get "$1") ;; file) v=$(file_get "$1") ;; *) v="" ;; esac
    if [ -n "$v" ]; then printf %s "$v"; return 0; fi
  done
  return 1
}

# secret_set NAME BACKEND  (value on stdin)
secret_set() {
  local name=$1 backend=$2 v t
  IFS= read -r v || true
  [ -n "$v" ] || die "empty value"
  case $backend in
    keyring)
      if command -v secret-tool >/dev/null 2>&1; then
        printf %s "$v" | secret-tool store --label="devsandbox $name" service devsandbox name "$name"
      elif [ "$(uname -s)" = Darwin ] && command -v security >/dev/null 2>&1; then
        # macOS `security` only accepts the value as an argument (briefly visible to local ps).
        security add-generic-password -U -s devsandbox -a "$name" -w "$v"
      else die "no keyring tool (secret-tool or macOS security) available"; fi ;;
    file)
      ( umask 077; mkdir -p "$CONFIG_HOME" ); chmod 700 "$CONFIG_HOME"
      ( umask 077
        t=$(mktemp "$CONFIG_HOME/.secrets.XXXXXX")
        { [ -f "$SECRETS_FILE" ] && grep -v "^$name=" "$SECRETS_FILE"; printf '%s=%s\n' "$name" "$v"; } > "$t" || true
        mv "$t" "$SECRETS_FILE" )
      chmod 600 "$SECRETS_FILE" ;;
    *) die "unknown backend $backend" ;;
  esac
}

secret_default_backend() {
  local b
  for b in $SECRET_BACKENDS; do
    case $b in keyring) keyring_available && { echo keyring; return; } ;; file) echo file; return ;; esac
  done
  echo file
}

# ------------------------------------------------------------------ misc
container_ip() { # service -> IP on the sandbox network
  local id
  id=$(dc ps -q "$1" 2>/dev/null | head -n1)
  [ -n "$id" ] || return 1
  "$ENGINE" inspect -f "{{with index .NetworkSettings.Networks \"$SANDBOX_NET\"}}{{.IPAddress}}{{end}}" "$id"
}

wait_for() { # description, tries, command...
  local what=$1 tries=$2 i=0; shift 2
  until "$@" >/dev/null 2>&1; do
    i=$((i + 1)); [ "$i" -lt "$tries" ] || die "timed out waiting for $what"
    sleep 1
  done
}
