#!/bin/sh
# Reads NAME=VALUE lines on stdin into tmpfs, then signals readiness.
# Run via: <engine> compose exec -T <service> inject   (secrets never touch argv, env or disk)
set -eu
umask 077
S=/run/secrets
n=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  name=${line%%=*}
  val=${line#*=}
  case $name in ''|*[!A-Za-z0-9_]*) echo "inject: bad secret name" >&2; exit 1 ;; esac
  case $val in ''|*[!A-Za-z0-9._~+/=:-]*) echo "inject: secret $name is empty or has unsupported characters" >&2; exit 1 ;; esac
  printf '%s' "$val" > "$S/$name"
  n=$((n + 1))
done
: > "$S/.ready"
echo "injected $n secret(s)"
