#!/usr/bin/env bash
# Run on the HOST. Stores the Claude credential where only claude-proxy gets it.
#   ./set-token.sh           paste a token you already have
#   ./set-token.sh --login   create a subscription token in a throwaway container
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir="$HOME/.config/claude-sandbox"

if [[ "${1:-}" == --login ]]; then
  image=$(docker build -q --target dev "$here")
  docker run --rm -it --cap-drop ALL --security-opt no-new-privileges "$image" claude setup-token
fi

read -rsp "Paste token (sk-ant-oat... or sk-ant-api...): " token; echo
token=${token//[[:space:]]/}
[[ "$token" =~ ^sk-ant-(oat|api)[A-Za-z0-9_-]+$ ]] || { echo "That does not look like a Claude token." >&2; exit 1; }

mkdir -p "$dir"; chmod 700 "$dir"
(umask 077; printf '%s\n' "$token" > "$dir/token")
chmod 600 "$dir/token"
echo "Saved to $dir/token"
if [[ "$token" == sk-ant-api* ]]; then
  echo "API key: also swap CLAUDE_CODE_OAUTH_TOKEN for ANTHROPIC_AUTH_TOKEN in compose.yaml."
fi
echo "If a sandbox is already running, restart its claude-proxy container."
