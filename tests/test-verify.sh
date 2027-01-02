#!/bin/sh
# Build the image and check the container end to end.
# Runs on the host (Docker or Podman) or inside the devcontainer (Podman).
# Set CONTAINER_RUNTIME to force a runtime, VERIFY_UP=1 to also run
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

image="devcontainer-verify"
echo "== build ($rt)"
"$rt" build -t "$image" -f Dockerfile .

# Use the same runArgs the devcontainer uses, so the check matches reality.
run_args=$(grep -o '"--[^"]*"' devcontainer.json | tr -d '"' | tr '\n' ' ')

# shellcheck disable=SC2086 # run_args is a list of separate flags
run() { "$rt" run --rm $run_args -v "$PWD:/workspace:ro" -w /workspace "$image" "$@"; }

echo "== non-root user"
[ "$(run id -u)" != "0" ] || {
  echo "verify: container runs as root" >&2
  exit 1
}

echo "== tools on PATH"
run sh -c 'for t in git podman hadolint shellcheck shfmt prettier markdownlint devcontainer; do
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
