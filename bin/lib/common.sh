#!/bin/sh
# Shared setup for bin/up and bin/down. Source it; do not run it.
# Sets: rt (container runtime), repo, project, name, container, image, mount.
# Reads CONTAINER_RUNTIME (docker or podman; default: first one installed).
# shellcheck disable=SC2034 # variables are used by the scripts that source this

repo=$(cd "$(dirname "$0")/.." && pwd -P)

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
container="$name-devcontainer"
image="$name-devcontainer-image"
mount="/workspaces/$name"

# Run a command, or only print it when UP_DRY_RUN=1.
run() {
  if [ "${UP_DRY_RUN:-0}" = "1" ]; then
    printf '%s\n' "$*"
  else
    "$@"
  fi
}
