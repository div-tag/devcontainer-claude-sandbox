# syntax=docker/dockerfile:1
# Three images from one Ubuntu base:
#   dev          - where you, Claude and npm packages run. Never sees a real key.
#   claude-proxy - holds the real key and adds it to requests to Anthropic.
#   egress       - the firewall: a domain allowlist, the only way out for `dev`.

ARG NODE_VERSION=24
FROM node:${NODE_VERSION}-bookworm-slim AS node

FROM ubuntu:latest AS base
ENV LANG=C.UTF-8
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

# --------------------------------------------------------------- claude-proxy
FROM base AS claude-proxy
RUN apt-get update \
 && apt-get install -y --no-install-recommends nginx-light \
 && rm -rf /var/lib/apt/lists/*
COPY claude-proxy/nginx.conf /etc/nginx/nginx.conf
COPY --chmod=755 claude-proxy/entrypoint.sh /entrypoint.sh
ENTRYPOINT ["/entrypoint.sh"]

# --------------------------------------------------------------------- egress
FROM base AS egress
RUN apt-get update \
 && apt-get install -y --no-install-recommends squid \
 && rm -rf /var/lib/apt/lists/*
COPY egress/squid.conf /etc/squid/squid.conf
USER proxy
ENTRYPOINT ["squid", "-N", "-f", "/etc/squid/squid.conf"]

# ------------------------------------------------------------------------ dev
FROM base AS dev
ARG OMZ_REF=master
ARG CLAUDE_SIGNER_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE

# Deliberately absent: sudo, openssh-client, docker CLI.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      fd-find fzf git gnupg jq less neovim procps ripgrep unzip zsh \
 && rm -rf /var/lib/apt/lists/*

# Claude Code from Anthropic's signed apt repo. Root-owned, so code running as
# `dev` cannot replace the binary. Updates arrive when you rebuild the image.
RUN install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://downloads.claude.ai/keys/claude-code.asc -o /etc/apt/keyrings/claude-code.asc \
 && test "$(gpg --show-keys --with-colons /etc/apt/keyrings/claude-code.asc | awk -F: '$1=="pub"{p=1} $1=="fpr"&&p{print $10; p=0}')" = "$CLAUDE_SIGNER_FPR" \
 && echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main" \
      > /etc/apt/sources.list.d/claude-code.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends claude-code \
 && rm -rf /var/lib/apt/lists/*

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

RUN git clone --depth 1 --branch "$OMZ_REF" https://github.com/ohmyzsh/ohmyzsh.git /opt/oh-my-zsh \
 && rm -rf /opt/oh-my-zsh/.git

# ubuntu:latest ships an `ubuntu` user on uid 1000; replace it with ours.
RUN (userdel -r ubuntu 2>/dev/null || true) \
 && useradd --create-home --uid 1000 --user-group --shell /usr/bin/zsh dev \
 && git config --system --add safe.directory /workspace
COPY dev/managed-settings.json /etc/claude-code/managed-settings.json
COPY --chown=dev:dev dev/zshrc /home/dev/.zshrc

USER dev
# Seeds the named volume on first use, which skips the login wizard.
RUN mkdir -p ~/.claude ~/.npm-global ~/.cache/oh-my-zsh/completions \
 && echo '{"hasCompletedOnboarding": true}' > ~/.claude/.claude.json
WORKDIR /workspace
CMD ["sleep", "infinity"]
