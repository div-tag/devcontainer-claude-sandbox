# syntax=docker/dockerfile:1
# Targets built from one ubuntu:latest base:
#   dev            untrusted workloads; never sees a real secret
#   secrets-proxy  nginx; injects real secrets into allowed requests
#   egress         squid; the firewall (domain allowlist)
#   mitm           mitmproxy; optional placeholder substitution for arbitrary clients

ARG NODE_VERSION=24
ARG NODE_STAGE=node-none

FROM ubuntu:latest AS base
ENV LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive

# --------------------------------------------------------------- node (optional)
FROM node:${NODE_VERSION}-bookworm-slim AS node-official
RUN mkdir -p /out/bin /out/lib \
 && cp -a /usr/local/bin/node /out/bin/ \
 && cp -a /usr/local/lib/node_modules /out/lib/

FROM base AS node-none
RUN mkdir -p /out/bin /out/lib/node_modules

# ------------------------------------------------------------------ secrets-proxy
FROM base AS secrets-proxy
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl nginx-light \
 && rm -rf /var/lib/apt/lists/*
COPY proxy/nginx.conf /etc/devsandbox/nginx.conf
COPY --chmod=755 proxy/inject.sh /usr/local/bin/inject
COPY --chmod=755 proxy/entrypoint.sh /usr/local/bin/entrypoint
USER www-data
ENTRYPOINT ["/usr/local/bin/entrypoint"]

# --------------------------------------------------------------------------- mitm
FROM base AS mitm
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates mitmproxy \
 && rm -rf /var/lib/apt/lists/*
COPY proxy/mitm_addon.py /etc/devsandbox/mitm_addon.py
COPY --chmod=755 proxy/inject.sh /usr/local/bin/inject
COPY --chmod=755 proxy/mitm-entrypoint.sh /usr/local/bin/entrypoint
USER www-data
ENTRYPOINT ["/usr/local/bin/entrypoint"]

# ------------------------------------------------------------------------- egress
FROM base AS egress
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates squid \
 && rm -rf /var/lib/apt/lists/*
COPY egress/squid.conf /etc/squid/squid.conf
USER proxy
ENTRYPOINT ["squid", "-N", "-f", "/etc/squid/squid.conf"]

# ---------------------------------------------------------------------------- dev
FROM ${NODE_STAGE} AS node-selected

FROM base AS dev
ARG HOST_UID=1000
ARG WITH_NODE=1
ARG WITH_CLAUDE=1
ARG WITH_ZSH=1
ARG OMZ_REF=master
ARG CLAUDE_SIGNER_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE

# Deliberately absent: sudo, ssh client, docker CLI.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git build-essential less procps \
 && if [ "$WITH_ZSH" = 1 ]; then \
      apt-get install -y --no-install-recommends zsh neovim fzf ripgrep fd-find unzip jq; \
    fi \
 && rm -rf /var/lib/apt/lists/*

# Claude Code from Anthropic's signed apt repo. Root-owned, so code running as `dev`
# cannot replace the binary. Updates arrive when you rebuild the image.
RUN if [ "$WITH_CLAUDE" = 1 ]; then \
      apt-get update && apt-get install -y --no-install-recommends gnupg \
   && install -d -m 0755 /etc/apt/keyrings \
   && curl -fsSL https://downloads.claude.ai/keys/claude-code.asc -o /etc/apt/keyrings/claude-code.asc \
   && test "$(gpg --show-keys --with-colons /etc/apt/keyrings/claude-code.asc | awk -F: '$1=="pub"{p=1} $1=="fpr"&&p{print $10; p=0}')" = "$CLAUDE_SIGNER_FPR" \
   && echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main" \
        > /etc/apt/sources.list.d/claude-code.list \
   && apt-get update && apt-get install -y --no-install-recommends claude-code \
   && apt-get purge -y gnupg && apt-get autoremove -y \
   && rm -rf /var/lib/apt/lists/*; \
    fi

COPY --from=node-selected /out/ /usr/local/
RUN if [ "$WITH_NODE" = 1 ]; then \
      ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
   && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx; \
    fi

RUN if [ "$WITH_ZSH" = 1 ]; then \
      git clone --depth 1 --branch "$OMZ_REF" https://github.com/ohmyzsh/ohmyzsh.git /opt/oh-my-zsh \
   && rm -rf /opt/oh-my-zsh/.git; \
    fi

# Optional extension point: local/build-extra.sh (git-ignored) runs here as root.
COPY dev/ /opt/devsandbox/dev/
RUN --mount=type=bind,source=.,target=/ctx,readonly \
    if [ -f /ctx/local/build-extra.sh ]; then sh /ctx/local/build-extra.sh; fi

# ubuntu:latest ships an `ubuntu` user on uid 1000; replace it with one matching the host user.
RUN (userdel -r ubuntu 2>/dev/null || true) \
 && shell=/bin/bash && if [ "$WITH_ZSH" = 1 ]; then shell=/usr/bin/zsh; fi \
 && useradd --create-home --uid "$HOST_UID" --user-group --shell "$shell" dev \
 && git config --system --add safe.directory /workspace \
 && install -D -m 0644 /opt/devsandbox/dev/managed-settings.json /etc/claude-code/managed-settings.json \
 && install -m 0644 -o dev -g dev /opt/devsandbox/dev/zshrc /home/dev/.zshrc \
 && install -m 0755 /opt/devsandbox/dev/dev-init /usr/local/bin/dev-init

USER dev
RUN mkdir -p ~/.claude ~/.npm-global ~/.cache/oh-my-zsh/completions
WORKDIR /workspace
CMD ["/usr/local/bin/dev-init"]
