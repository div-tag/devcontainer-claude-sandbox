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

# Common start-up for terminal commands that talk to the engine (not for bin/secret set/list/rm).
# Callers that start or recreate containers also call detect_runtime.
init_env() { load_config; detect_engine; setup_vars; }

# Two compose files, one project name. dev (compose.yaml) is also started by editors, under whatever
# project name they choose; the sidecars (compose.sidecars.yaml) are only ever started by bin/prepare.
# Containers are found by the devsandbox.project label, not by compose project (see dev_id).
export COMPOSE_IGNORE_ORPHANS=1   # each file sees the other's containers as orphans
dc_dev()      { "${COMPOSE[@]}" --project-directory "$SANDBOX_DIR" -f "$SANDBOX_DIR/compose.yaml" -p "$PROJECT" "$@"; }
dc_sidecars() { "${COMPOSE[@]}" --project-directory "$SANDBOX_DIR" -f "$SANDBOX_DIR/compose.sidecars.yaml" -p "$PROJECT" --profile '*' "$@"; }

# ------------------------------------------------------------------ generated .env
envline() { printf '%s="%s"\n' "$1" "$2"; }

# Uses globals set by setup_vars/detect_runtime/gen_* (missing ones fall back to safe defaults).
write_env() {
  local t
  t=$(mktemp "$SANDBOX_DIR/.env.XXXXXX") || die "cannot write $SANDBOX_DIR/.env"
  {
    echo "# generated by bin/prepare; do not edit"
    envline COMPOSE_PROJECT_NAME "$PROJECT"
    envline SANDBOX_PROJECT "$PROJECT"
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
  id=$(dc_sidecars ps -q "$1" 2>/dev/null | head -n1)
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

# ------------------------------------------------------------------ finding the dev container
# An editor starts dev under its own compose project name, so look it up by label, not by project.
dev_id() { # [-a: include stopped containers]; prints the id, empty when there is none
  local all=""; [ "${1:-}" != -a ] || all=a
  "$ENGINE" ps -q$all --filter "label=devsandbox.project=$PROJECT" --filter "label=com.docker.compose.service=dev" | head -n1
}

dev_exec() { # command...   (runs in the dev container, whoever started it)
  local id flags=-i
  id=$(dev_id) || true
  [ -n "$id" ] || die "dev container is not running (bin/up first)"
  if [ -t 0 ] && [ -t 1 ]; then flags=-it; fi
  "$ENGINE" exec $flags "$id" "$@"
}

dev_up() {
  dc_dev up -d dev >&2
  info ""
  info "Ready. Shell: $SANDBOX_DIR/bin/shell    Stop and clean up: $SANDBOX_DIR/bin/down"
}

# ------------------------------------------------------------------ locking and the watcher
# prepare and down must not run at the same time (the watcher calls down on its own).
lock_acquire() {
  local lock="$RUN_DIR.lock" i=0
  mkdir -p "$(dirname "$RUN_DIR")"
  until mkdir "$lock" 2>/dev/null; do
    if [ -f "$lock/pid" ] && ! kill -0 "$(cat "$lock/pid" 2>/dev/null)" 2>/dev/null; then rm -rf "$lock"; continue; fi
    i=$((i + 1)); [ "$i" -lt 240 ] || die "timed out waiting for another devsandbox command ($lock)"
    sleep 0.5
  done
  echo $$ > "$lock/pid"
  trap lock_release EXIT
}
lock_release() { rm -rf "$RUN_DIR.lock"; }

watcher_pid() { # prints the pid of a live bin/watch for this project, if any
  local p
  p=$(cat "$RUN_DIR/watch.pid" 2>/dev/null || true)
  [ -n "$p" ] || return 1
  # pid files can outlive a reboot; make sure the pid is still our watcher
  case "$(ps -p "$p" -o command= 2>/dev/null)" in *bin/watch*) echo "$p" ;; *) return 1 ;; esac
}

start_watcher() {
  watcher_pid >/dev/null && return 0
  nohup "$SANDBOX_DIR/bin/watch" > "$RUN_DIR/watch.log" 2>&1 < /dev/null &
  echo $! > "$RUN_DIR/watch.pid"
  disown 2>/dev/null || true
}

stop_watcher() {
  local p
  [ "${DSB_FROM_WATCH:-}" != 1 ] || return 0   # the watcher is our parent and exits by itself
  if p=$(watcher_pid); then kill "$p" 2>/dev/null || true; fi
  return 0
}

# ------------------------------------------------------------------ steps of bin/prepare
# These share state through globals: SECRET_STREAM, MISSING, USE_MITM, PASS_VARS, *_IP.

collect_secrets() {
  local n v
  [ -n "$(rules_active)" ] || die "proxy/rules.conf has no rules"
  SECRET_STREAM=""
  MISSING=""
  for n in $(rules_secret_names); do
    valid_secret_name "$n" || die "invalid secret name in rules.conf: $n"
    if v=$(secret_get "$n"); then SECRET_STREAM="$SECRET_STREAM$n=$v
"; else MISSING="$MISSING $n"; fi
  done
}

# dev.env (placeholders and proxy settings), passthrough.env and the firewall's extra hosts.
gen_dev_env() {
  local claude_auth=$CLAUDE_AUTH proxy_url p
  if [ "$claude_auth" = auto ]; then
    case "$(secret_get CLAUDE_TOKEN || true)" in sk-ant-api*) claude_auth=apikey ;; *) claude_auth=oauth ;; esac
  fi
  case $SECRETS_MODE in reverse) proxy_url=http://egress:3128 ;; *) proxy_url=http://mitm:8081 ;; esac
  USE_MITM=0; [ "$SECRETS_MODE" = reverse ] || USE_MITM=1
  {
    echo "# generated; placeholders only"
    if [ "$claude_auth" = apikey ]; then echo "ANTHROPIC_AUTH_TOKEN=placeholder"; else echo "CLAUDE_CODE_OAUTH_TOKEN=placeholder"; fi
    for p in HTTP_PROXY HTTPS_PROXY http_proxy https_proxy; do echo "$p=$proxy_url"; done
    echo "DEVSANDBOX=1"
    echo "DEVSANDBOX_RUNTIME=$SANDBOX_RUNTIME"
    echo "DEVSANDBOX_SECRETS_MODE=$SECRETS_MODE"
    if [ "$USE_MITM" = 1 ]; then
      for p in NODE_EXTRA_CA_CERTS SSL_CERT_FILE REQUESTS_CA_BUNDLE CURL_CA_BUNDLE GIT_SSL_CAINFO; do
        case $p in NODE_EXTRA_CA_CERTS) echo "$p=/etc/devsandbox/ca/mitm-ca.crt" ;; *) echo "$p=/etc/devsandbox/ca/bundle.crt" ;; esac
      done
      rules_active | awk 'NF >= 6 { print $6 "=placeholder:" $3 }'
    fi
  } > "$RUN_DIR/dev.env"

  PASS_VARS=""
  : > "$RUN_DIR/passthrough.env"; chmod 600 "$RUN_DIR/passthrough.env"
  if [ -f "$PASSTHROUGH_FILE" ]; then
    file_private "$PASSTHROUGH_FILE" || warn "$PASSTHROUGH_FILE is accessible by others (chmod 600)"
    grep -Ev '^[[:space:]]*(#|$)' "$PASSTHROUGH_FILE" > "$RUN_DIR/passthrough.env" || true
    PASS_VARS=$(cut -d= -f1 "$RUN_DIR/passthrough.env" | paste -sd, -)
  fi
  echo "DEVSANDBOX_PASSTHROUGH_VARS=$PASS_VARS" >> "$RUN_DIR/dev.env"

  if [ "$USE_MITM" = 1 ]; then rules_active | awk '{print $2}' | sort -u > "$RUN_DIR/egress/rules-hosts.txt"
  else : > "$RUN_DIR/egress/rules-hosts.txt"; fi
}

# Internal network, with no host gateway address where the engine supports it.
ensure_network() {
  ! "$ENGINE" network inspect "$SANDBOX_NET" >/dev/null 2>&1 || return 0
  "$ENGINE" network create --internal --label "devsandbox=$PROJECT" \
      -o com.docker.network.bridge.gateway_mode_ipv4=isolated "$SANDBOX_NET" >/dev/null 2>&1 \
  || "$ENGINE" network create --internal --label "devsandbox=$PROJECT" "$SANDBOX_NET" >/dev/null \
  || die "cannot create network $SANDBOX_NET"
  if [ "$ENGINE" = docker ] && ! "$ENGINE" network inspect "$SANDBOX_NET" -f '{{json .Options}}' 2>/dev/null | grep -q isolated; then
    warn "this engine ignored gateway_mode_ipv4=isolated (needs Docker 28+): host services bound to 0.0.0.0 may be reachable from the sandbox via the bridge address. Firewall them."
  fi
}

inject_secrets() { # service
  wait_for "$1 to start" 30 dc_sidecars exec -T "$1" true
  # A previous run's secrets live in tmpfs until restart; always start from a clean proxy.
  if dc_sidecars exec -T "$1" test -e /run/secrets/.ready >/dev/null 2>&1; then
    dc_sidecars restart "$1" >/dev/null 2>&1; wait_for "$1 to restart" 30 dc_sidecars exec -T "$1" true
  fi
  printf '%s' "$SECRET_STREAM" | dc_sidecars exec -T "$1" inject >&2
}

is_healthy() { # sidecar service
  local id
  id=$(dc_sidecars ps -q "$1" 2>/dev/null | head -n1)
  [ -n "$id" ] && [ "$("$ENGINE" inspect -f '{{.State.Health.Status}}' "$id" 2>/dev/null)" = healthy ]
}

# Starts the sidecars, injects secrets, waits until they are healthy and sets PROXY_IP/EGRESS_IP/MITM_IP.
# The dev container does not wait for them (it may be started by an editor), so this must.
start_sidecars() { # [build]
  local services="secrets-proxy egress"
  [ "${1:-0}" = 0 ] || { dc_sidecars build; dc_dev build; }
  [ "$USE_MITM" = 0 ] || services="$services mitm"
  # shellcheck disable=SC2086
  dc_sidecars up -d $services >&2

  inject_secrets secrets-proxy
  [ "$USE_MITM" = 0 ] || inject_secrets mitm
  wait_for "secrets-proxy to become healthy" 40 dc_sidecars exec -T secrets-proxy curl -fsS http://127.0.0.1:8080/healthz
  wait_for "egress to become healthy" 60 is_healthy egress
  SECRET_STREAM=""

  PROXY_IP=$(container_ip secrets-proxy) || die "secrets-proxy is not running"
  EGRESS_IP=$(container_ip egress) || die "egress is not running"
  MITM_IP=""
  if [ "$USE_MITM" = 1 ]; then
    MITM_IP=$(container_ip mitm) || die "mitm is not running"
    wait_for "mitm CA" 30 dc_sidecars exec -T mitm test -s /run/mitm/mitmproxy-ca-cert.pem
    dc_sidecars exec -T mitm cat /run/mitm/mitmproxy-ca-cert.pem > "$RUN_DIR/ca/mitm-ca.crt"
    { dc_sidecars exec -T secrets-proxy cat /etc/ssl/certs/ca-certificates.crt; cat "$RUN_DIR/ca/mitm-ca.crt"; } > "$RUN_DIR/ca/bundle.crt"
  fi
}

# PROJECT_MOUNT=copy: seed the project volume (only if empty).
seed_copy_volume() {
  local vol=${PROJECT}_sandbox-project
  dc_dev up --no-start dev >&2
  if [ -z "$("$ENGINE" run --rm -v "$vol:/dst" --entrypoint sh "$DEV_IMAGE" -c 'ls -A /dst | head -n1')" ]; then
    info "copying project into volume $vol ..."
    tar -C "$PROJECT_DIR" --exclude=./.devcontainer -cf - . \
      | "$ENGINE" run --rm -i -u 0 -v "$vol:/dst" --entrypoint sh "$DEV_IMAGE" -c "tar -xf - -C /dst && chown -R $HOST_UID:$HOST_UID /dst"
  fi
}
