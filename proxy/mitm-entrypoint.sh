#!/bin/sh
set -eu
umask 077
S=/run/secrets
while [ ! -e "$S/.ready" ]; do sleep 0.3; done

# Only hosts named in rules are intercepted; everything else is a blind TLS tunnel to egress.
hosts=$(grep -v '^[[:space:]]*#' /etc/devsandbox/rules.conf | awk 'NF >= 5 {print $2}' | sort -u | sed 's/\./\\./g' | paste -sd'|' -)
exec mitmdump --listen-host 0.0.0.0 --listen-port 8081 \
  --mode upstream:http://egress:3128 \
  --set confdir=/run/mitm \
  --set "ignore_hosts=^(?!(?:$hosts)(?::|\$))" \
  -s /etc/devsandbox/mitm_addon.py
