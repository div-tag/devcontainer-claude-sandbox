#!/usr/bin/env bash
# Runs INSIDE the sandbox (bin/verify does this for you):  bash .devcontainer/lib/verify-inside.sh
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
blocked() { local d=$1; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
works()   { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
tcp()  { timeout 4 bash -c "exec 3<>/dev/tcp/$1/$2"; }
code() { curl -s -o /dev/null -m 15 -w '%{http_code}' "$@"; }

echo "Network"
blocked "no direct route to the internet"          tcp 1.1.1.1 443
blocked "no cloud metadata service"                tcp 169.254.169.254 80
blocked "no default route"                         grep -qP '^\S+\t00000000\t' /proc/net/route
blocked "no external DNS (no DNS exfiltration)"    timeout 6 getent hosts example.com
blocked "unlisted host refused by firewall"        curl -sf -m 10 https://example.com
blocked "raw IP refused by firewall"               curl -sfk -m 10 https://1.1.1.1
blocked "plain http refused by firewall"           curl -sf -m 10 http://registry.npmjs.org
blocked "api.anthropic.com not reachable directly" curl -s -m 10 https://api.anthropic.com
works   "allowlisted host reachable (npm registry)" curl -sf -m 15 https://registry.npmjs.org/is-odd

echo "Secrets"
works   "secrets-proxy is up"                      curl -sf --noproxy '*' http://secrets-proxy:8080/healthz
[ "$(code --noproxy '*' http://secrets-proxy:8080/anthropic/v1/files)" = 404 ] && ok "non-allowed API paths refused" || bad "non-allowed API paths refused"
blocked "no real token in any readable environment" \
  bash -c "cat /proc/[0-9]*/environ 2>/dev/null | tr '\0' '\n' | grep -E 'sk-ant-(oat|api)[0-9]'"
blocked "no real token in home or /run"            grep -rqsE 'sk-ant-(oat|api)[0-9]{2}-[A-Za-z0-9_-]{20}' "$HOME/.claude" "$HOME/.config" /run
if [ -n "${DEVSANDBOX_PASSTHROUGH_VARS:-}" ]; then
  printf '  WARN  passthrough secrets are visible here: %s\n' "$DEVSANDBOX_PASSTHROUGH_VARS"
else ok "no passthrough secrets configured"; fi

echo "Container"
[[ $(id -u) != 0 ]] && ok "not root" || bad "not root"
[[ $(awk '/^CapBnd/{print $2}' /proc/self/status) =~ ^0+$ ]] && ok "no capabilities" || bad "no capabilities"
[[ $(awk '/^NoNewPrivs/{print $2}' /proc/self/status) == 1 ]] && ok "no privilege escalation" || bad "no privilege escalation"
blocked "no docker/podman socket"                  test -e /var/run/docker.sock -o -e /run/podman/podman.sock
blocked ".devcontainer is read-only"               touch /workspace/.devcontainer/.probe
if [ -d /workspace/.git/hooks ] && mountpoint -q /workspace/.git/hooks 2>/dev/null; then
  blocked ".git/hooks is read-only"                touch /workspace/.git/hooks/.probe
fi
if command -v claude >/dev/null 2>&1; then blocked "claude binary is not replaceable" test -w "$(readlink -f "$(command -v claude)")"; fi
blocked "no SSH agent forwarded"                   test -n "${SSH_AUTH_SOCK:-}" -a -S "${SSH_AUTH_SOCK:-/nonexistent}"
blocked "no git credential helper"                 git config --get credential.helper
exit $fail
