#!/usr/bin/env bash
# Run INSIDE the sandbox:  bash .devcontainer/verify.sh
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
blocked() { local d=$1; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
works()   { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
tcp() { timeout 4 bash -c "exec 3<>/dev/tcp/$1/$2"; }
code() { curl -s -o /dev/null -m 15 -w '%{http_code}' "$@"; }

echo Network
blocked "no direct route to the internet"       tcp 1.1.1.1 443
blocked "no cloud metadata service"             tcp 169.254.169.254 80
blocked "no default gateway"                    grep -qP '^\S+\t00000000\t' /proc/net/route
blocked "no external DNS (no DNS exfiltration)" timeout 6 getent hosts example.com
blocked "unlisted host refused by firewall"     curl -sf -m 10 https://example.com
blocked "raw IP refused by firewall"            curl -sfk -m 10 https://1.1.1.1
blocked "plain http refused by firewall"        curl -sf -m 10 http://registry.npmjs.org
blocked "api.anthropic.com not reachable directly" curl -s -m 10 https://api.anthropic.com
works   "npm registry reachable"                curl -sf -m 15 https://registry.npmjs.org/is-odd

echo Claude credential
works   "claude-proxy is up"                    curl -sf --noproxy '*' http://claude-proxy:8080/healthz
[[ $(code --noproxy '*' http://claude-proxy:8080/v1/files) == 404 ]] && ok "non-inference API paths refused" || bad "non-inference API paths refused"
blocked "no real token in any readable environment" \
  bash -c "cat /proc/[0-9]*/environ 2>/dev/null | tr '\0' '\n' | grep -E 'sk-ant-(oat|api)[0-9]'"
blocked "no real token in home or /run" grep -rqsE 'sk-ant-(oat|api)[0-9]{2}-[A-Za-z0-9_-]{20}' "$HOME/.claude" "$HOME/.config" /run

echo Container
[[ $(id -u) != 0 ]] && ok "not root" || bad "not root"
[[ $(awk '/^CapBnd/{print $2}' /proc/self/status) =~ ^0+$ ]] && ok "no capabilities, even for root" || bad "no capabilities, even for root"
[[ $(awk '/^NoNewPrivs/{print $2}' /proc/self/status) == 1 ]] && ok "no privilege escalation" || bad "no privilege escalation"
blocked "no docker socket"                      test -e /var/run/docker.sock
blocked ".devcontainer is read-only"            touch /workspace/.devcontainer/.probe
blocked "claude binary is not replaceable"      test -w "$(readlink -f "$(command -v claude)")"

echo "Credentials forwarded by the editor"
socks=$(find /tmp -maxdepth 2 \( -name 'vscode-ssh-auth-*.sock' -o -name 'vscode-remote-containers-ipc-*.sock' \) 2>/dev/null)
[[ -z $socks ]] && ok "no forwarded SSH agent or git credential socket" || bad "editor is forwarding host credentials: $socks"
blocked "no git credential helper"              git config --get credential.helper

exit $fail
