#!/bin/sh
# Waits for bin/prepare to inject secrets, renders nginx locations from rules.conf, runs nginx.
set -eu
umask 077
S=/run/secrets
RULES=/etc/devsandbox/rules.conf
OUT=/run/nginx/rules.conf

# Serve /healthz only after secrets arrive, so dependants never start against an empty proxy.
while [ ! -e "$S/.ready" ]; do sleep 0.3; done

ns=$(awk '/^nameserver/{print $2; exit}' /etc/resolv.conf)
: > "$OUT"
echo "resolver $ns valid=60s ipv6=off;" >> "$OUT"

grep -v '^[[:space:]]*#' "$RULES" | awk 'NF >= 5' > /tmp/rules.active
while read -r name host secret style path _env; do
  case $name in *[!A-Za-z0-9_-]*) echo "bad rule name: $name" >&2; exit 1 ;; esac
  case $host in *[!A-Za-z0-9.:-]*) echo "bad upstream host: $host" >&2; exit 1 ;; esac
  if printf %s "$path" | grep -q '[^][A-Za-z0-9_./|()?*+^$:-]'; then echo "unsupported character in path regex: $path" >&2; exit 1; fi
  p=${path#^}; p=${p%\$}

  if [ ! -s "$S/$secret" ]; then
    echo "rule $name: secret $secret not configured, returning 503" >&2
    printf 'location ^~ /%s/ { return 503 "secret %s is not configured\\n"; }\n' "$name" "$secret" >> "$OUT"
    continue
  fi
  token=$(cat "$S/$secret")
  auth=""; key=""; cname=""; cval=""
  case $style in
    bearer) auth="Bearer $token" ;;
    auto)
      case $token in
        sk-ant-oat*) auth="Bearer $token" ;;
        sk-ant-api*) key=$token ;;
        *) echo "rule $name: auto needs an sk-ant-oat/api token" >&2; exit 1 ;;
      esac ;;
    header:*)
      hn=${style#header:}
      case $hn in ''|*[!A-Za-z0-9-]*) echo "bad header name: $hn" >&2; exit 1 ;; esac
      case $(printf %s "$hn" | tr 'A-Z' 'a-z') in
        authorization) auth=$token ;;
        x-api-key) key=$token ;;
        *) cname=$hn; cval=$token ;;
      esac ;;
    *) echo "rule $name: unknown auth_style $style" >&2; exit 1 ;;
  esac

  {
    printf 'location ~ "^/%s(?<upath>%s)$" {\n' "$name" "$p"
    printf '  proxy_pass https://%s$upath$is_args$args;\n' "$host"
    cat <<CONF
  proxy_http_version 1.1;
  proxy_ssl_server_name on;
  proxy_ssl_name $host;
  proxy_ssl_verify on;
  proxy_ssl_verify_depth 4;
  proxy_ssl_trusted_certificate /etc/ssl/certs/ca-certificates.crt;
  proxy_set_header Host $host;
  proxy_set_header Connection "";
  proxy_set_header Cookie "";
  proxy_set_header Proxy-Authorization "";
  proxy_set_header Authorization "$auth";
  proxy_set_header X-Api-Key "$key";
CONF
    [ -z "$cname" ] || printf '  proxy_set_header %s "%s";\n' "$cname" "$cval"
    cat <<'CONF'
  proxy_buffering off;
  proxy_read_timeout 15m;
  proxy_send_timeout 5m;
}
CONF
  } >> "$OUT"
done < /tmp/rules.active

exec nginx -e /dev/stderr -c /etc/devsandbox/nginx.conf -g 'daemon off;'
