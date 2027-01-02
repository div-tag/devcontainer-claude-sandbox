#!/bin/sh
# Check the command-line launchers bin/up and bin/down, the runtime detector
# and the editor cleanup. Runs anywhere: the checks use dry runs and a stub
# engine, so they need no container runtime. With CLI_E2E=1 (set by
# `tests/run.sh --e2e`) it also starts real containers, and needs docker or
# podman with compose. Set CONTAINER_RUNTIME to force an engine. Run it
# through tests/run.sh, which provides TEST_TMP.
set -eu

cd "$(dirname "$0")/.."
tmp="${TEST_TMP:?run this test through tests/run.sh}/cli"
mkdir -p "$tmp/bin"
repo=$PWD
# shellcheck source=../bin/lib/common.sh
. bin/lib/common.sh

status=0
fail() {
  echo "cli: $1" >&2
  status=1
}
tmp_before=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | wc -l)

for f in bin/up bin/down bin/lib/common.sh bin/lib/detect-runtime.sh bin/lib/editor.sh; do
  sh -n "$f" || fail "$f has a syntax error"
done
for f in bin/up bin/down bin/lib/detect-runtime.sh bin/lib/editor.sh; do
  sh "$f" --help >/dev/null || fail "$f --help failed"
done
{ [ -x bin/up ] && [ -x bin/down ]; } || fail "bin/up and bin/down must be executable"

# --- Dry runs: names and commands ---------------------------------------------
dry() { UP_DRY_RUN=1 CONTAINER_RUNTIME=docker "$@" 2>&1; }

out=$(dry sh bin/up -- id -u) || fail "bin/up dry run failed"
printf '%s\n' "$out" | grep -F " up -d --build" | grep -qF "compose/compose.yaml" ||
  fail "bin/up does not run compose up -d --build on compose/compose.yaml"
printf '%s\n' "$out" | grep -qF "detect-runtime.sh --cli" || fail "bin/up does not detect the runtime"
printf '%s\n' "$out" | grep -qF " dev id -u" || fail "bin/up does not exec in service dev"
printf '%s\n' "$out" | grep -qF -- "-p $prefix-default " || fail "bin/up does not name the instance by kind"
out=$(DEVCONTAINER_RUNTIME=kata dry sh bin/up -- true) || fail "bin/up dry run with kata failed"
printf '%s\n' "$out" | grep -qF -- "-p $prefix-kata " ||
  fail "a different runtime must be a different compose project"

out=$(dry sh bin/down) || fail "bin/down dry run failed"
for kind in $KINDS; do
  printf '%s\n' "$out" | grep -F -- "-p $prefix-$kind " | grep -qF " down -v --rmi local --remove-orphans -t 1" ||
    fail "bin/down does not fully remove the $kind instance"
done
out=$(dry sh bin/down kata) || fail "bin/down kata dry run failed"
if printf '%s\n' "$out" | grep -qF -- "-p $prefix-default "; then
  fail "bin/down kata touched another runtime"
fi
if sh bin/down bogus >/dev/null 2>&1; then fail "bin/down accepts an unknown runtime"; fi

# --- A stub engine for the rest ---------------------------------------------
# Logs "<DEVCONTAINER_ID>|<args>" to STUB_LOG. Answers `info` with STUB_RUNTIMES,
# fails `compose run` when runtime.yaml names a runtime in STUB_FAIL, reports
# compose projects in STUB_INSTANCES, and editor containers: STUB_EDITOR_ALL
# (ps -aq), the running lists popped line by line from the file STUB_SEQ.
cat >"$tmp/bin/docker" <<'STUB'
#!/bin/sh
echo "${DEVCONTAINER_ID:-}|$*" >>"$STUB_LOG"
pop() {
  [ -s "$1" ] || return 0
  head -n 1 "$1"
  tail -n +2 "$1" >"$1.n"
  mv "$1.n" "$1"
}
case "$1" in
  info) printf '{%s}\n' "$STUB_RUNTIMES" ;;
  inspect) echo "$STUB_EDITOR_PROJECT" ;;
  compose)
    case " $* " in
      *" run "*)
        for r in $STUB_FAIL; do
          grep -q "runtime: $r\$" "$XDG_RUNTIME_DIR/devcontainer/$DEVCONTAINER_ID/runtime.yaml" && exit 1
        done
        ;;
    esac
    ;;
  ps)
    case " $* " in
      *"label=com.docker.compose.project="*)
        for p in $STUB_INSTANCES; do case " $* " in *"=$p "*) echo "c-$p" ;; esac; done
        ;;
      *"label=devcontainer.local_folder="*)
        case " $* " in
          *" -aq "*) for i in $STUB_EDITOR_ALL; do echo "$i"; done ;;
          *) pop "$STUB_SEQ" ;;
        esac
        ;;
      *"label=devcontainer.local_folder "*) for i in $STUB_EDITOR_RUNNING; do echo "$i"; done ;;
    esac
    ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/docker"

export STUB_LOG="$tmp/stub.log"
STUB_RUNTIMES='"runc":{"path":"runc"},"runsc":{"path":"runsc"},"kata":{"path":"kata"}'
STUB_FAIL="" STUB_INSTANCES="" STUB_EDITOR_ALL="" STUB_EDITOR_RUNNING="" STUB_EDITOR_PROJECT=edproj
STUB_SEQ="$tmp/seq"
export STUB_RUNTIMES STUB_FAIL STUB_INSTANCES STUB_EDITOR_ALL STUB_EDITOR_RUNNING STUB_EDITOR_PROJECT STUB_SEQ
# stub <xdg dir> cmd...: run a command against the stub engine and that dir.
stub() {
  _xdg=$1
  shift
  PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$_xdg" CONTAINER_RUNTIME=docker "$@"
}
fresh() { # fresh <name>: an empty XDG dir and log; prints the path
  mkdir -p "$tmp/$1"
  : >"$STUB_LOG"
  : >"$STUB_SEQ"
  printf '%s\n' "$tmp/$1"
}
# clear <dir>: delete the files and empty directories under it.
clear_dir() {
  find "$1" -type f -delete
  find "$1" -mindepth 1 -type d -empty -delete
}

# --- Detection order, and a probe that leaves nothing --------------------------
detect() { # detect <failing runtimes> [runtimes]: prints "<kind> <runtime line>"
  STUB_FAIL="$1"
  [ -z "${2:-}" ] || STUB_RUNTIMES="$2"
  x=$(fresh xdg-detect)
  k=$(stub "$x" sh bin/lib/detect-runtime.sh --cli 2>/dev/null) || {
    fail "detect-runtime failed (failing: '$1')"
    return 0
  }
  f="$x/devcontainer/$(instance_id "$k")/runtime.yaml"
  [ -f "$f" ] || fail "no runtime.yaml for the chosen kind '$k'"
  echo "$k $(grep 'runtime:' "$f" || true)"
  [ "$(find "$x" -name runtime.yaml | wc -l)" -eq 1 ] || fail "detector left more than one runtime.yaml"
  if find "$x" -name '*-probe-*' | grep -q .; then fail "detector left a probe behind"; fi
  grep -q -- "-probe-.* down -v --rmi local" "$STUB_LOG" || fail "detector did not remove its probe project"
  if find "$x" -name 'tmp.*' | grep -q .; then fail "detector left a temporary file"; fi
  clear_dir "$x"
}
all="$STUB_RUNTIMES"
[ "$(detect "")" = "kata     runtime: kata" ] || fail "kata is not preferred"
[ "$(detect "kata")" = "gvisor     runtime: runsc" ] || fail "gvisor is not the fallback for kata"
[ "$(detect "kata runsc")" = "default " ] || fail "engine default is not the last fallback"
[ "$(detect "" '"runc":{"path":"runc"}')" = "default " ] || fail "an engine with only runc should use the default"
STUB_RUNTIMES="$all"
STUB_FAIL=""

# --- The path matches compose/compose.yaml ------------------------------------
include=$(grep -o '\${XDG_RUNTIME_DIR[^ ]*' compose/compose.yaml)
check_path() { # $1 = auto or cli, $2 = XDG_RUNTIME_DIR state, $3 = XDG_CACHE_HOME state
  x=$(fresh xdg-path)
  (
    unset XDG_RUNTIME_DIR XDG_CACHE_HOME DEVCONTAINER_ID
    HOME="$x/home"
    export HOME
    case "$2" in set) XDG_RUNTIME_DIR="$x/run" ;; empty) XDG_RUNTIME_DIR="" ;; esac
    case "$3" in set) XDG_CACHE_HOME="$x/cache" ;; empty) XDG_CACHE_HOME="" ;; esac
    [ "$2" = unset ] || export XDG_RUNTIME_DIR
    [ "$3" = unset ] || export XDG_CACHE_HOME
    arg=""
    [ "$1" = auto ] || arg="--cli"
    # shellcheck disable=SC2086 # arg is empty or one flag
    CONTAINER_RUNTIME=docker DEVCONTAINER_RUNTIME=default sh bin/lib/detect-runtime.sh $arg >/dev/null 2>&1 || exit 1
    [ "$1" = auto ] || DEVCONTAINER_ID=$(instance_id default)
    # Expand the include path exactly as compose does.
    expected=$(eval "printf '%s' \"$include\"")
    [ -f "$expected" ] || exit 2
    [ "$expected" = "$(state_dir)/${DEVCONTAINER_ID:-auto}/runtime.yaml" ] || exit 3
  ) && rc=0 || rc=$?
  case $rc in
    0) ;;
    1) fail "detect-runtime failed ($1, XDG_RUNTIME_DIR $2, XDG_CACHE_HOME $3)" ;;
    *) fail "runtime.yaml is not where compose.yaml reads it ($1, XDG_RUNTIME_DIR $2, XDG_CACHE_HOME $3)" ;;
  esac
  [ "$(find "$x" -name runtime.yaml | wc -l)" -eq 1 ] ||
    fail "runtime.yaml was not written to exactly one place ($1, XDG_RUNTIME_DIR $2, XDG_CACHE_HOME $3)"
  clear_dir "$x"
}
for mode in auto cli; do
  for run_state in set empty unset; do
    for cache_state in set unset; do
      check_path "$mode" "$run_state" "$cache_state"
    done
  done
done

# --- bin/down removes exactly what exists, and its files ----------------------
x=$(fresh xdg-down)
DEVCONTAINER_RUNTIME=default stub "$x" sh bin/lib/detect-runtime.sh --cli >/dev/null 2>&1
DEVCONTAINER_RUNTIME=kata stub "$x" sh bin/lib/detect-runtime.sh --cli >/dev/null 2>&1
STUB_INSTANCES="$prefix-kata"
stub "$x" sh bin/down >/dev/null 2>&1 || fail "bin/down failed against the stub"
grep -qF -- "-p $prefix-kata -f $repo/compose/compose.yaml down -v --rmi local --remove-orphans -t 1" "$STUB_LOG" ||
  fail "bin/down did not remove the kata instance"
if grep -qF -- "-p $prefix-default" "$STUB_LOG"; then fail "bin/down removed an instance that does not exist"; fi
[ ! -e "$x/devcontainer/$prefix-kata/runtime.yaml" ] || fail "bin/down left the kata runtime file"
STUB_INSTANCES=""
clear_dir "$x"

# --- Editors: sweep, and the shared auto file ---------------------------------
x=$(fresh xdg-sweep)
stub "$x" sh bin/lib/detect-runtime.sh >/dev/null 2>&1 # the auto file
STUB_EDITOR_ALL="a b"
STUB_EDITOR_RUNNING="b"
printf 'b\n' >"$STUB_SEQ" # b is running
stub "$x" sh bin/lib/editor.sh sweep >/dev/null 2>&1 || fail "editor.sh sweep failed"
grep -qF -- "-p edproj -f $repo/compose/compose.yaml down -v --rmi local" "$STUB_LOG" ||
  fail "sweep did not remove the stopped editor project"
[ -f "$x/devcontainer/auto/runtime.yaml" ] || fail "sweep removed the auto file while an editor is running"
STUB_EDITOR_RUNNING=""
printf '\n' >"$STUB_SEQ"
stub "$x" sh bin/lib/editor.sh sweep >/dev/null 2>&1 || fail "editor.sh sweep failed"
[ ! -e "$x/devcontainer/auto/runtime.yaml" ] || fail "sweep kept the auto file with no editor running"
clear_dir "$x"

# --- Editors: the watcher ------------------------------------------------------
watch() { # watch <xdg>: a short-timeout watcher
  CLEANUP_START_TIMEOUT=1 CLEANUP_GRACE=0 stub "$1" sh bin/lib/editor.sh watch >/dev/null 2>&1
}
STUB_EDITOR_ALL="c1"
# appears, stops, is swept
x=$(fresh xdg-watch)
printf 'c1\nc1\nc1\n\n' >"$STUB_SEQ"
watch "$x" || fail "watcher failed"
grep -qF -- "-p edproj -f $repo/compose/compose.yaml down -v --rmi local" "$STUB_LOG" ||
  fail "watcher did not remove a stopped container"
[ "$(grep -c '|wait ' "$STUB_LOG")" -eq 1 ] || fail "watcher did not wait for the container"
if find "$x" -name 'watch-*' | grep -q .; then fail "watcher left its lock"; fi
clear_dir "$x"
# restarted during the grace period: wait again, remove once
x=$(fresh xdg-watch2)
printf 'c1\nc1\nc1\nc1\nc1\n\n' >"$STUB_SEQ"
watch "$x" || fail "watcher failed on restart"
[ "$(grep -c '|wait ' "$STUB_LOG")" -eq 2 ] || fail "watcher did not wait again after a restart"
[ "$(grep -c -- '-p edproj .* down' "$STUB_LOG")" -eq 1 ] || fail "watcher removed more or less than once"
clear_dir "$x"
# never appears: exits cleanly, removes nothing
x=$(fresh xdg-watch3)
watch "$x" || fail "watcher failed when no container appears"
if grep -q ' down ' "$STUB_LOG"; then fail "watcher removed something when no container appeared"; fi
clear_dir "$x"
# a live watcher holds the lock; a dead one's lock is replaced
x=$(fresh xdg-watch4)
lock="$x/devcontainer/watch-$name.lock"
mkdir -p "$lock"
sleep 30 &
live=$!
echo "$live" >"$lock/pid"
watch "$x" || fail "second watcher failed"
[ "$(cat "$lock/pid")" = "$live" ] || fail "a second watcher took over a live watcher's lock"
kill "$live"
wait "$live" 2>/dev/null || true
watch "$x" || fail "watcher failed with a stale lock"
[ ! -e "$lock" ] || fail "watcher kept a stale lock"
clear_dir "$x"

[ "$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | wc -l)" -eq "$tmp_before" ] ||
  fail "a script created temporary files under /tmp"

if [ "${CLI_E2E:-0}" = "1" ]; then
  echo "== real up and down"
  need_engine
  got=$(DEVCONTAINER_RUNTIME=default sh bin/up -- id -u) || fail "bin/up failed"
  [ "$got" != "0" ] || fail "bin/up runs as root"
  [ "$got" = "" ] && fail "bin/up printed no uid"
  instance_exists "$(instance_id default)" || fail "no default instance after bin/up"
  for kind in kata gvisor; do
    if DEVCONTAINER_RUNTIME=$kind sh bin/up -- true >/dev/null 2>&1; then
      echo "cli: $kind instance started next to the default one"
    fi
  done
  sh bin/down || fail "bin/down failed"
  for kind in $KINDS; do
    if instance_exists "$(instance_id "$kind")"; then fail "bin/down left the $kind instance"; fi
    [ ! -e "$(state_dir)/$(instance_id "$kind")" ] || fail "bin/down left the $kind runtime file"
  done
fi

[ "$status" -eq 0 ] && echo "cli: OK"
exit "$status"
