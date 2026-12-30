#!/usr/bin/env bash
# Runs on the HOST before the sandbox starts (devcontainer.json initializeCommand).
# Puts the credential at ~/.config/claude-sandbox/run/token, the file compose.yaml
# mounts into claude-proxy. The source is the system keyring or the plain file,
# depending on the backend chosen by set-token.sh.
set -euo pipefail
dir="$HOME/.config/claude-sandbox"
backend=file; [[ -f "$dir/backend" ]] && backend=$(<"$dir/backend")

# Keep the runtime copy off disk where possible: on Linux, use the user's tmpfs.
mkdir -p "$dir"; chmod 700 "$dir"
if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && ! -e "$dir/run" ]]; then
  mkdir -p -m 700 "$XDG_RUNTIME_DIR/claude-sandbox"
  ln -s "$XDG_RUNTIME_DIR/claude-sandbox" "$dir/run"
fi
mkdir -p "$dir/run"; chmod 700 "$dir/run"

case "$backend" in
  keyring)
    if command -v secret-tool >/dev/null; then
      token=$(secret-tool lookup service claude-sandbox account token) || token=
    elif command -v security >/dev/null; then
      token=$(security find-generic-password -s claude-sandbox -a token -w) || token=
    else
      echo "No keyring tool found (need secret-tool or macOS security)." >&2; exit 1
    fi
    [[ -n "$token" ]] || { echo "Keyring has no Claude token. Run set-token.sh --keyring." >&2; exit 1; }
    ;;
  file)
    [[ -f "$dir/token" ]] || { echo "No token. Run set-token.sh first." >&2; exit 1; }
    token=$(<"$dir/token")
    ;;
  *) echo "Unknown backend '$backend' in $dir/backend" >&2; exit 1 ;;
esac

(umask 077; printf '%s\n' "$token" > "$dir/run/token")
