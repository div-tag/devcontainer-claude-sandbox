#!/bin/sh
# Editor support, run on the host by devcontainer.json (initializeCommand).
# Editors can only stop a container when they close, not remove it, so this
# removes what they leave behind. Usage: sh bin/lib/editor.sh init|sweep|watch
#   init   sweep, choose the runtime for the editor, start a watcher
#   sweep  remove this project's stopped editor containers, their image and
#          network, and the shared "auto" runtime file when no editor is left
#   watch  wait until the editor's container stops, then sweep
# Environment: CONTAINER_RUNTIME, CLEANUP_START_TIMEOUT (seconds to wait for
# the container to appear, default 300), CLEANUP_GRACE (seconds to wait after
# it stops, in case the editor restarts it, default 10), UP_DRY_RUN=1.
set -eu

repo=$(cd "$(dirname "$0")/../.." && pwd -P)
# shellcheck source=common.sh
. "$repo/bin/lib/common.sh"
help_flag "$@"
need_engine

# VS Code and the devcontainer CLI label their containers with the folder.
label="devcontainer.local_folder=$project"

project_container() { "$rt" ps "$@" --filter "label=$label" | head -n 1; }

sweep() {
  running=$("$rt" ps -q --filter "label=$label" | tr '\n' ' ')
  for id in $("$rt" ps -aq --filter "label=$label"); do
    case " $running " in *" $id "*) continue ;; esac
    compose_project=$("$rt" inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$id")
    [ -z "$compose_project" ] || remove_instance "$compose_project" auto
  done
  # The auto file is shared by all editor containers and needed for their stop.
  if [ -z "$("$rt" ps -q --filter label=devcontainer.local_folder)" ]; then
    remove_runtime auto
  fi
}

watch() {
  mkdir -p "$(state_dir)"
  lock="$(state_dir)/watch-$name.lock"
  if ! mkdir "$lock" 2>/dev/null; then
    pid=$(cat "$lock/pid" 2>/dev/null || true)
    # One watcher per project; a lock whose owner is gone is stale.
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then exit 0; fi
    rm -f "$lock/pid"
    rmdir "$lock" 2>/dev/null || exit 0
    mkdir "$lock" || exit 0
  fi
  echo $$ >"$lock/pid"
  trap 'rm -f "$lock/pid"; rmdir "$lock"; prune_state' EXIT
  trap 'exit 1' INT TERM HUP

  # The container does not exist yet when initializeCommand starts us.
  waited=0
  until [ -n "$(project_container -q)" ]; do
    [ "$waited" -lt "${CLEANUP_START_TIMEOUT:-300}" ] || exit 0
    sleep 1
    waited=$((waited + 1))
  done
  # Wait for it to stop; if the editor restarted it meanwhile, wait again.
  while [ -n "$(project_container -q)" ]; do
    "$rt" wait "$(project_container -q)" >/dev/null 2>&1 || true
    sleep "${CLEANUP_GRACE:-10}"
  done
  sweep
}

init() {
  sweep
  sh "$repo/bin/lib/detect-runtime.sh" >/dev/null
  # Detached, with no inherited output, so the editor does not wait for it.
  nohup sh "$repo/bin/lib/editor.sh" watch >/dev/null 2>&1 &
}

case "${1:-}" in
  init | sweep | watch) "$1" ;;
  *)
    usage >&2
    exit 2
    ;;
esac
