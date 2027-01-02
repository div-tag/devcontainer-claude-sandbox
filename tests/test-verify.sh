#!/bin/sh
# Build the image and check the container end to end, through the same
# compose files the editors and bin/up use. Runs on the host (Docker or
# Podman with compose) or inside the devcontainer (Podman).
# Set CONTAINER_RUNTIME to force an engine, DEVCONTAINER_RUNTIME (default,
# kata, gvisor) to force the container runtime, VERIFY_UP=1 to also run
# `devcontainer up` (nested when run inside the container).
set -eu

cd "$(dirname "$0")/.."

rt="${CONTAINER_RUNTIME:-}"
if [ -z "$rt" ]; then
  for candidate in docker podman; do
    if command -v "$candidate" >/dev/null 2>&1; then
      rt="$candidate"
      break
    fi
  done
fi
[ -n "$rt" ] || {
  echo "verify: need docker or podman" >&2
  exit 1
}
export CONTAINER_RUNTIME="$rt"

project="devcontainer-verify"
compose() { "$rt" compose -p "$project" -f compose/compose.yaml "$@"; }

echo "== runtime detection ($rt)"
sh bin/lib/detect-runtime.sh

echo "== build"
compose build dev
trap 'compose down -t 1 >/dev/null 2>&1 || true' EXIT

# The project is mounted read-only, as a check that nothing needs to write to it.
run() { PROJECT_DIR="$PWD" compose run --rm --no-deps -T -v "$PWD:/workspace:ro" -w /workspace dev "$@"; }

echo "== non-root user"
[ "$(run id -u)" != "0" ] || {
  echo "verify: container runs as root" >&2
  exit 1
}

echo "== tools on PATH"
run sh -c 'for t in git podman hadolint shellcheck shfmt yamllint prettier markdownlint devcontainer; do
  command -v "$t" >/dev/null || { echo "missing: $t" >&2; exit 1; }
done'

echo "== workspace readable, home writable"
run sh -c 'test -r devcontainer.json && touch "$HOME/.verify" && rm "$HOME/.verify"'

echo "== nested rootless podman"
run podman run --rm docker.io/library/hello-world >/dev/null

if [ "${VERIFY_UP:-0}" = "1" ]; then
  echo "== devcontainer up ($rt)"
  devcontainer up --docker-path "$rt" --workspace-folder "$PWD" \
    --config "$PWD/devcontainer.json"
fi

echo "verify: OK"
