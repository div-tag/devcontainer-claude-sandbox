#!/bin/sh
# Build the image and check the container end to end, through the same
# compose files and shared code the editors and bin/up use, then check that
# tearing it down leaves nothing behind. Runs on the host (Docker or Podman
# with compose) or inside the devcontainer (Podman).
# Set CONTAINER_RUNTIME to force an engine, DEVCONTAINER_RUNTIME (default,
# kata, gvisor) to force the container runtime, VERIFY_UP=1 to also run
# `devcontainer up` (nested when run inside the container).
set -eu

cd "$(dirname "$0")/.."
repo=$PWD
# shellcheck source=../bin/lib/common.sh
. bin/lib/common.sh
need_engine
export CONTAINER_RUNTIME="$rt"

echo "== runtime detection ($rt)"
kind=$(sh bin/lib/detect-runtime.sh --cli)
id=$(instance_id "$kind")
trap 'remove_instance "$id" || true' EXIT

echo "== build"
compose "$id" build dev

# The project is mounted read-only, as a check that nothing needs to write to it.
in_dev() { compose "$id" run --rm --no-deps -T -v "$PWD:/workspace:ro" -w /workspace dev "$@"; }

echo "== non-root user"
[ "$(in_dev id -u)" != "0" ] || {
  echo "verify: container runs as root" >&2
  exit 1
}

echo "== tools on PATH"
in_dev sh -c 'for t in git podman hadolint shellcheck shfmt yamllint prettier markdownlint devcontainer; do
  command -v "$t" >/dev/null || { echo "missing: $t" >&2; exit 1; }
done'

echo "== workspace readable, home writable"
in_dev sh -c 'test -r devcontainer.json && touch "$HOME/.verify" && rm "$HOME/.verify"'

echo "== nested rootless podman"
in_dev podman run --rm docker.io/library/hello-world >/dev/null

if [ "${VERIFY_UP:-0}" = "1" ]; then
  echo "== devcontainer up ($rt)"
  devcontainer up --docker-path "$rt" --workspace-folder "$PWD" \
    --config "$PWD/devcontainer.json"
fi

echo "== teardown leaves nothing behind"
trap - EXIT
remove_instance "$id"
if instance_exists "$id"; then
  echo "verify: containers or images of $id remain" >&2
  exit 1
fi
if [ -e "$(runtime_file "$id")" ]; then
  echo "verify: runtime file of $id remains" >&2
  exit 1
fi

echo "verify: OK"
