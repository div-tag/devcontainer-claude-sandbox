#!/usr/bin/env bash
# Run on the HOST. Stores the Claude credential where only claude-proxy gets it.
#   ./set-token.sh                    paste a token; store it in a file
#   ./set-token.sh --keyring          paste a token; store it in the system keyring
#   ./set-token.sh --login [--keyring]  create a subscription token in a throwaway container first
# Keyring support: Linux (secret-tool / libsecret) and macOS (security).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir="$HOME/.config/claude-sandbox"
login=0; backend=file
for a in "$@"; do
  case "$a" in
    --login) login=1 ;;
    --keyring) backend=keyring ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done

if [[ $backend == keyring ]]; then
  command -v secret-tool >/dev/null || command -v security >/dev/null \
    || { echo "--keyring needs secret-tool (libsecret-tools) or macOS 'security'." >&2; exit 1; }
fi

if (( login )); then
  image=$(docker build -q --target dev "$here")
  docker run --rm -it --cap-drop ALL --security-opt no-new-privileges "$image" claude setup-token
fi

read -rsp "Paste token (sk-ant-oat... or sk-ant-api...): " token; echo
token=${token//[[:space:]]/}
[[ "$token" =~ ^sk-ant-(oat|api)[A-Za-z0-9_-]+$ ]] || { echo "That does not look like a Claude token." >&2; exit 1; }

mkdir -p "$dir"; chmod 700 "$dir"
if [[ $backend == keyring ]]; then
  if command -v secret-tool >/dev/null; then
    printf %s "$token" | secret-tool store --label="Claude sandbox token" service claude-sandbox account token
  else
    # Note: macOS 'security' takes the secret as an argument, briefly visible in ps.
    security add-generic-password -U -s claude-sandbox -a token -w "$token"
  fi
  rm -f "$dir/token"          # don't leave an old plaintext copy behind
  echo "Saved to the system keyring (service: claude-sandbox)."
else
  (umask 077; printf '%s\n' "$token" > "$dir/token")
  chmod 600 "$dir/token"
  echo "Saved to $dir/token"
fi
printf '%s\n' "$backend" > "$dir/backend"

if [[ "$token" == sk-ant-api* ]]; then
  echo "API key: also swap CLAUDE_CODE_OAUTH_TOKEN for ANTHROPIC_AUTH_TOKEN in compose.yaml."
fi
echo "If a sandbox is already running, run fetch-token.sh, then restart its claude-proxy container."
