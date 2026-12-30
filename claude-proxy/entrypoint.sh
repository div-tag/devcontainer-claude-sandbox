#!/bin/sh
# Turns the mounted token into nginx variables on tmpfs, then starts nginx.
set -eu
umask 077
token=$(tr -d '[:space:]' < /run/secrets/claude_token)

case "$token" in
  *[!A-Za-z0-9_-]*) echo "token file contains unexpected characters" >&2; exit 1 ;;
  sk-ant-oat*) bearer="Bearer $token"; key="" ;;   # `claude setup-token`
  sk-ant-api*) bearer="";              key="$token" ;;   # Console API key
  *) echo "token file must hold a sk-ant-oat… or sk-ant-api… credential" >&2; exit 1 ;;
esac

# `map` is just nginx's way of defining a constant. An empty value makes nginx
# omit that header altogether.
cat > /run/credential.conf <<CONF
map "" \$upstream_bearer  { default "$bearer"; }
map "" \$upstream_api_key { default "$key"; }
CONF
exec nginx -g 'daemon off;'
