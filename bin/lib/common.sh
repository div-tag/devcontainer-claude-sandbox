#!/bin/sh
# Shared code for the scripts in bin/ and bin/lib/. Source it; do not run it.
# The caller sets repo first when it is not directly under bin/. Sourcing sets
# project, name, prefix, compose_file, mount and exports PROJECT_DIR; it needs
# no container engine. Call need_engine to find one (CONTAINER_RUNTIME, else
# docker, else podman) and set rt. Every file the scripts create lives under
# state_dir, which is on the tmpfs (XDG_RUNTIME_DIR) or in the cache folder.
# Scripts only ever delete the files they wrote there, one by one.
# shellcheck disable=SC2034 # variables are used by the scripts that source this

[ -n "${repo:-}" ] || repo=$(cd "$(dirname "$0")/.." && pwd -P)

# Installed as .devcontainer/: the project is its parent. Otherwise use the
# git toplevel of the current directory, or the directory itself.
if [ "$(basename "$repo")" = ".devcontainer" ]; then
  project=$(dirname "$repo")
else
  project=$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)
fi

# Container names allow [a-zA-Z0-9][a-zA-Z0-9_.-]; normalize the project name.
name=$(basename "$project" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9_.-]/-/g; s/^[^a-z0-9]*//')
[ -n "$name" ] || name="project"
prefix="$name-devcontainer"
KINDS="default kata gvisor"
compose_file="$repo/compose/compose.yaml"
mount="/workspaces/project" # must match compose/compose.dev.yaml
PROJECT_DIR="$project"
export PROJECT_DIR

# --- Scripts ----------------------------------------------------------------

# Print the leading comment block of the running script.
usage() { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; }

# Call as `help_flag "$@"`: print usage and exit for -h or --help.
help_flag() {
  case "${1:-}" in -h | --help)
    usage
    exit 0
    ;;
  esac
}

# Find the container engine and set rt.
need_engine() {
  rt="${CONTAINER_RUNTIME:-}"
  if [ -z "$rt" ]; then
    for candidate in docker podman; do
      if command -v "$candidate" >/dev/null 2>&1; then
        rt="$candidate"
        break
      fi
    done
  fi
  if [ -z "$rt" ]; then
    echo "$(basename "$0"): need docker or podman (or set CONTAINER_RUNTIME)" >&2
    exit 1
  fi
}

# Run a command, or only print it (to stderr) when UP_DRY_RUN=1.
run() {
  if [ "${UP_DRY_RUN:-0}" = "1" ]; then
    printf '%s\n' "$*" >&2
  else
    "$@"
  fi
}

# --- Files: all under state_dir ----------------------------------------------

# Keep this rule identical to the include path in compose/compose.yaml.
state_dir() { printf '%s/devcontainer\n' "${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}"; }
runtime_file() { printf '%s/%s/runtime.yaml\n' "$(state_dir)" "$1"; }
tmp_file() {
  mkdir -p "$(state_dir)" && mktemp "$(state_dir)/tmp.XXXXXX"
}
# Remove state_dir when nothing is left in it.
prune_state() { rmdir "$(state_dir)" 2>/dev/null || true; }

# --- Instances: one compose project per project and runtime kind -------------

instance_id() { printf '%s-%s\n' "$prefix" "$1"; }

# compose_as <project> <runtime id> args...: run compose for a project whose
# runtime.yaml is <runtime id> (see compose/compose.yaml).
compose_as() {
  DEVCONTAINER_ID=$2
  export DEVCONTAINER_ID
  _project=$1
  shift 2
  run "$rt" compose -p "$_project" -f "$compose_file" "$@"
}
compose() { # compose <instance id> args...
  _id=$1
  shift
  compose_as "$_id" "$_id" "$@"
}

# write_runtime <runtime id> <kind> <name>: write that instance's runtime.yaml
# from the template for kind, naming runtime <name>. Atomic.
write_runtime() {
  [ "${UP_DRY_RUN:-0}" != "1" ] || return 0
  _file=$(runtime_file "$1")
  mkdir -p "$(dirname "$_file")" || return 1
  _tmp=$(tmp_file) || return 1
  sed "s|RUNTIME_NAME|$3|" "$repo/compose/runtime/$2.yaml" >"$_tmp"
  # Rootless Podman outside: keep the host uid so the mount is writable.
  case "$(basename "$rt")" in podman) printf '    userns_mode: keep-id\n' >>"$_tmp" ;; esac
  chmod 644 "$_tmp"
  mv "$_tmp" "$_file"
}

# remove_runtime <runtime id>: delete that instance's runtime.yaml, and its
# directory and state_dir once they are empty.
remove_runtime() {
  run rm -f "$(runtime_file "$1")"
  rmdir "$(dirname "$(runtime_file "$1")")" 2>/dev/null || true
  prune_state
}

# instance_exists <project>: does the engine hold any container or image of it?
instance_exists() {
  [ "${UP_DRY_RUN:-0}" != "1" ] || return 0
  _label="label=com.docker.compose.project=$1"
  [ -n "$("$rt" ps -aq --filter "$_label" 2>/dev/null)" ] ||
    [ -n "$("$rt" images -q --filter "$_label" 2>/dev/null)" ]
}

# remove_instance <project> [runtime id]: remove everything compose created for
# the project (containers, network, volumes, built image) and its runtime file.
# The runtime id defaults to the project; editors use auto, whose file is
# shared and is removed by bin/lib/editor.sh instead.
remove_instance() {
  _rid=${2:-$1}
  # Compose reads runtime.yaml even to remove things, so recreate it if lost.
  [ -f "$(runtime_file "$_rid")" ] || write_runtime "$_rid" default "" || return 1
  compose_as "$1" "$_rid" down -v --rmi local --remove-orphans -t 1 || return 1
  [ "$_rid" = auto ] || remove_runtime "$_rid"
}
