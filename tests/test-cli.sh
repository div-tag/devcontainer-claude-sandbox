#!/bin/sh
# Check the command-line launchers bin/up and bin/down and the runtime
# detector. Runs anywhere: the checks use dry runs and a stub engine, so they
# need no container runtime. With CLI_E2E=1 (set by `tests/run.sh --e2e`) it
# also starts a real container, and needs docker or podman with compose. Set
# CONTAINER_RUNTIME to force a runtime.
set -eu

cd "$(dirname "$0")/.."
repo=$PWD

status=0
fail() {
  echo "cli: $1" >&2
  status=1
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for f in bin/up bin/down bin/lib/common.sh bin/lib/detect-runtime.sh; do
  sh -n "$f" || fail "$f has a syntax error"
done
for f in bin/up bin/down; do
  [ -x "$f" ] || fail "$f is not executable"
  sh "$f" --help >/dev/null || fail "$f --help failed"
done

out=$(UP_DRY_RUN=1 CONTAINER_RUNTIME=docker sh bin/up -- id -u) ||
  fail "bin/up dry run failed"
printf '%s\n' "$out" | grep -F " up -d --build" | grep -qF "compose/compose.yaml" ||
  fail "bin/up does not run compose up -d --build on compose/compose.yaml"
printf '%s\n' "$out" | grep -qF "detect-runtime.sh" || fail "bin/up does not detect the runtime"
printf '%s\n' "$out" | grep -qF " exec " || fail "bin/up does not exec a command"
printf '%s\n' "$out" | grep -qF " dev id -u" || fail "bin/up does not exec in service dev"

out=$(UP_DRY_RUN=1 CONTAINER_RUNTIME=docker sh bin/down) ||
  fail "bin/down dry run failed"
printf '%s\n' "$out" | grep -qF " down " || fail "bin/down does not run compose down"

# --- Detector, with a stub engine -----------------------------------------
# The stub answers `info` with the runtimes in STUB_RUNTIMES, and fails the
# compose smoke test when runtime.yaml names a runtime in STUB_FAIL.
mkdir "$tmp/bin"
cat >"$tmp/bin/docker" <<'STUB'
#!/bin/sh
case "$1" in
  info) printf '{%s}\n' "$STUB_RUNTIMES" ;;
  compose)
    case " $* " in
      *" run "*)
        for r in $STUB_FAIL; do
          grep -q "runtime: $r\$" "$XDG_RUNTIME_DIR/devcontainer/runtime.yaml" && exit 1
        done
        ;;
    esac
    ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/docker"

detect() { # $1 = STUB_RUNTIMES, $2 = STUB_FAIL; prints the chosen runtime line
  rm -rf "$tmp/xdg"
  mkdir "$tmp/xdg"
  PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$tmp/xdg" CONTAINER_RUNTIME=docker \
    STUB_RUNTIMES="$1" STUB_FAIL="$2" sh "$repo/bin/lib/detect-runtime.sh" >/dev/null 2>&1 || {
    fail "detect-runtime failed with runtimes '$1'"
    return
  }
  grep "runtime:" "$tmp/xdg/devcontainer/runtime.yaml" || echo "runtime: none"
}

all='"runc":{"path":"runc"},"runsc":{"path":"runsc"},"kata":{"path":"kata"}'
[ "$(detect "$all" "")" = "    runtime: kata" ] || fail "kata is not preferred"
[ "$(detect "$all" "kata")" = "    runtime: runsc" ] || fail "gvisor is not the fallback for kata"
[ "$(detect "$all" "kata runsc")" = "runtime: none" ] || fail "engine default is not the last fallback"
[ "$(detect '"runc":{"path":"runc"}' "")" = "runtime: none" ] || fail "runc-only engine should use the default"

# The output path follows compose/compose.yaml for every XDG combination.
include=$(grep -o '\${XDG_RUNTIME_DIR[^ ]*' compose/compose.yaml)
check_path() { # $1 = XDG_RUNTIME_DIR state, $2 = XDG_CACHE_HOME state (set, empty, unset)
  rm -rf "$tmp/x"
  mkdir -p "$tmp/x/run" "$tmp/x/cache" "$tmp/x/home"
  (
    unset XDG_RUNTIME_DIR XDG_CACHE_HOME
    HOME="$tmp/x/home"
    export HOME
    case "$1" in set) XDG_RUNTIME_DIR="$tmp/x/run" ;; empty) XDG_RUNTIME_DIR="" ;; esac
    case "$2" in set) XDG_CACHE_HOME="$tmp/x/cache" ;; empty) XDG_CACHE_HOME="" ;; esac
    [ "$1" = unset ] || export XDG_RUNTIME_DIR
    [ "$2" = unset ] || export XDG_CACHE_HOME
    CONTAINER_RUNTIME=docker DEVCONTAINER_RUNTIME=default \
      sh "$repo/bin/lib/detect-runtime.sh" >/dev/null || exit 1
    # Expand the include path exactly as compose does.
    expected=$(eval "printf '%s' \"$include\"")
    [ -f "$expected" ] || exit 2
  )
  case $? in
    0) ;;
    1) fail "detect-runtime failed with XDG_RUNTIME_DIR $1, XDG_CACHE_HOME $2" ;;
    *) fail "runtime.yaml is not where compose.yaml reads it (XDG_RUNTIME_DIR $1, XDG_CACHE_HOME $2)" ;;
  esac
  [ "$(find "$tmp/x" -name runtime.yaml | wc -l)" -eq 1 ] ||
    fail "runtime.yaml was not written to exactly one place (XDG_RUNTIME_DIR $1, XDG_CACHE_HOME $2)"
}
for run_state in set empty unset; do
  for cache_state in set unset; do
    check_path "$run_state" "$cache_state"
  done
done

if [ "${CLI_E2E:-0}" = "1" ]; then
  echo "== real up and down"
  got=$(sh bin/up -- id -u) || fail "bin/up failed"
  [ "$got" != "0" ] || fail "bin/up runs as root"
  [ "$got" = "" ] && fail "bin/up printed no uid"
  sh bin/down || fail "bin/down failed"
fi

[ "$status" -eq 0 ] && echo "cli: OK"
exit "$status"
