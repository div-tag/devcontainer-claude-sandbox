#!/bin/sh
# Run every check. Single source of truth for agents and humans.
# Must run inside the devcontainer, where the linters are installed.
set -eu

cd "$(dirname "$0")/.."

for tool in hadolint shellcheck shfmt prettier markdownlint yamllint; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "lint: '$tool' not found. Run this from inside the devcontainer." >&2
    exit 1
  fi
done

# Tracked plus new, unignored files, so unstaged additions are also checked.
all_files=$(git ls-files --cached --others --exclude-standard)

shell_files=""
prettier_files=""
markdown_files=""
yaml_files=""
for f in $all_files; do
  case "$f" in
    *.sh | bin/up | bin/down) shell_files="$shell_files $f" ;;
  esac
  case "$f" in
    *.json | .prettierrc) prettier_files="$prettier_files $f" ;;
  esac
  case "$f" in
    *.yaml | *.yml)
      prettier_files="$prettier_files $f"
      yaml_files="$yaml_files $f"
      ;;
  esac
  case "$f" in
    *.md)
      prettier_files="$prettier_files $f"
      markdown_files="$markdown_files $f"
      ;;
  esac
done

echo "== hadolint"
hadolint compose/Dockerfile
if [ -n "$shell_files" ]; then
  echo "== shellcheck (POSIX sh)"
  # shellcheck disable=SC2086 # word splitting of the file list is intended
  shellcheck -s sh $shell_files
  echo "== shfmt"
  # shellcheck disable=SC2086
  shfmt -ln posix -d $shell_files
fi
if [ -n "$prettier_files" ]; then
  echo "== prettier"
  # shellcheck disable=SC2086
  prettier --check $prettier_files
fi
if [ -n "$yaml_files" ]; then
  echo "== yamllint"
  # shellcheck disable=SC2086
  yamllint --strict -c .yamllint.yaml $yaml_files
fi
if [ -n "$markdown_files" ]; then
  echo "== markdownlint"
  # shellcheck disable=SC2086
  markdownlint $markdown_files
fi
# Validate the merged Compose model when an engine with compose is present.
if docker compose version >/dev/null 2>&1; then
  echo "== docker compose config"
  tmp="${TEST_TMP:?run this test through tests/run.sh}/lint"
  mkdir -p "$tmp"
  repo=$PWD
  # shellcheck source=../bin/lib/common.sh
  . bin/lib/common.sh
  XDG_RUNTIME_DIR="$tmp" CONTAINER_RUNTIME=docker DEVCONTAINER_RUNTIME=default \
    sh bin/lib/detect-runtime.sh --cli >/dev/null
  XDG_RUNTIME_DIR="$tmp" DEVCONTAINER_ID="$(instance_id default)" \
    docker compose -f compose/compose.yaml config -q
fi
echo "lint: OK"
