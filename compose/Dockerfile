# syntax=docker/dockerfile:1
FROM ubuntu:latest

ARG USERNAME=dev
ARG USER_UID=1000
ARG HADOLINT_VERSION=v2.12.0

# DOC-TOOLS: git curl podman fuse-overlayfs slirp4netns shellcheck shfmt yamllint hadolint nodejs prettier markdownlint-cli @devcontainers/cli
# Every name above must be installed below and explained in docs/decisions.md.

# --- Base tools and nested rootless Podman ---------------------------------
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates curl git less \
        podman uidmap fuse-overlayfs slirp4netns \
    && rm -rf /var/lib/apt/lists/*

# --- Non-root user (Ubuntu 24.04+ ships "ubuntu" as uid 1000; rename it) ----
RUN if id -u ubuntu >/dev/null 2>&1; then \
        usermod -l "$USERNAME" -d "/home/$USERNAME" -m ubuntu \
        && groupmod -n "$USERNAME" ubuntu; \
    else \
        useradd -m -u "$USER_UID" -s /bin/bash "$USERNAME"; \
    fi \
    && touch /etc/subuid /etc/subgid \
    && sed -i "/^ubuntu:/d;/^$USERNAME:/d" /etc/subuid /etc/subgid \
    && echo "$USERNAME:100000:65536" >> /etc/subuid \
    && echo "$USERNAME:100000:65536" >> /etc/subgid

# --- Podman settings for running inside a container ------------------------
RUN mkdir -p "/home/$USERNAME/.config/containers" \
    && printf '%s\n' '[engine]' 'cgroup_manager = "cgroupfs"' 'events_logger = "file"' \
        > "/home/$USERNAME/.config/containers/containers.conf" \
    && printf '%s\n' '[storage]' 'driver = "overlay"' '[storage.options.overlay]' \
        'mount_program = "/usr/bin/fuse-overlayfs"' \
        > "/home/$USERNAME/.config/containers/storage.conf" \
    && chown -R "$USERNAME:$USERNAME" "/home/$USERNAME/.config"

# --- BEGIN linters (split out here if a lean deployed image is wanted) -----
RUN apt-get update \
    && apt-get install -y --no-install-recommends shellcheck shfmt yamllint \
    && rm -rf /var/lib/apt/lists/* \
    && arch="$(dpkg --print-architecture)" \
    && case "$arch" in amd64) hl=x86_64 ;; arm64) hl=arm64 ;; *) echo "unsupported arch: $arch" >&2; exit 1 ;; esac \
    && curl -fsSL -o /usr/local/bin/hadolint \
        "https://github.com/hadolint/hadolint/releases/download/${HADOLINT_VERSION}/hadolint-Linux-${hl}" \
    && chmod +x /usr/local/bin/hadolint

# --- BEGIN node tools: prettier, markdownlint-cli, devcontainer CLI --------
RUN apt-get update \
    && apt-get install -y --no-install-recommends nodejs npm \
    && rm -rf /var/lib/apt/lists/* \
    && npm install -g prettier markdownlint-cli @devcontainers/cli \
    && npm cache clean --force
# --- END linters -----------------------------------------------------------

USER dev
WORKDIR /home/dev
