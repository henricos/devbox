FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

ARG IMAGE_VERSION=dev
ARG BUILD_DATE

# A failed download must fail the build, including on the left side of a pipe
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=pt_BR.UTF-8 \
    LC_ALL=pt_BR.UTF-8 \
    NVM_DIR=/home/developer/.nvm \
    PWTEST_CLI_HEADLESS=1

# BUILD_DATE changes on every release, invalidating this layer and — through
# Docker's layer cache cascade — every layer that follows, so every release
# rebuilds the tools from scratch instead of reusing stale @latest versions
# from the Buildx/GHA cache.
RUN echo "cache-bust: ${BUILD_DATE:-}"

# System packages — upgraded first, since the base image lags behind the
# security updates. openssh-server generates host keys on install: they are
# removed in this same layer, because a private key in any layer of a public
# image is readable by anyone. The entrypoint creates them at runtime.
RUN apt-get update && apt-get upgrade -y && apt-get install -y \
    curl wget git ca-certificates gnupg \
    openssh-server \
    python3 python3-pip python3-venv \
    postgresql-client \
    tmux htop nano jq bc age sudo build-essential \
    locales \
    libgtk-3-0t64 libdbus-glib-1-2 libasound2t64 libx11-xcb1 fonts-liberation xvfb \
    && apt-get install -y --no-install-recommends ffmpeg \
    && rm -f /etc/ssh/ssh_host_* \
    && locale-gen pt_BR.UTF-8 \
    && update-locale LANG=pt_BR.UTF-8 LC_ALL=pt_BR.UTF-8 \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# Vendor apt repositories: Docker CLI (connects to the host daemon via socket
# volume mount), gh, Azure CLI and cloudflared
RUN keyrings=/usr/share/keyrings \
    && curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o "$keyrings/docker.gpg" \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "$keyrings/githubcli.gpg" \
    && curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor -o "$keyrings/microsoft.gpg" \
    && curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "$keyrings/cloudflare.gpg" \
    && chmod 644 "$keyrings"/{docker,githubcli,microsoft,cloudflare}.gpg \
    && add_repo() { echo "deb [arch=amd64 signed-by=$keyrings/$1.gpg] $2" > "/etc/apt/sources.list.d/$1.list"; } \
    && add_repo docker "https://download.docker.com/linux/ubuntu noble stable" \
    && add_repo githubcli "https://cli.github.com/packages stable main" \
    && add_repo microsoft "https://packages.microsoft.com/repos/azure-cli/ noble main" \
    && add_repo cloudflare "https://pkg.cloudflare.com/cloudflared any main" \
    && apt-get update && apt-get install -y docker-ce-cli gh azure-cli cloudflared \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# yq, sops, uv, yt-dlp and excalirender — through the same script that updates them in a
# running container
COPY --chmod=755 devbox-update /usr/local/bin/devbox-update
RUN devbox-update yq sops python excalirender

# Non-root user — rename the ubuntu user (UID 1000) to developer, a neutral name
# not tied to any specific AI tool, since none is preinstalled in this image
RUN usermod -l developer ubuntu && \
    usermod -d /home/developer -m developer && \
    groupmod -n developer ubuntu

# Passwordless sudo — this is a single-user personal workstation (only the
# owner holds the SSH key), so gating ad-hoc installs behind a password
# prompt adds friction without a real security boundary to protect.
RUN echo "developer ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/developer \
    && chmod 0440 /etc/sudoers.d/developer

# Suppress the "Last login" line on SSH connect, so the tmux-menu picker is
# the first thing the operator sees
RUN touch /home/developer/.hushlogin \
    && chown developer:developer /home/developer/.hushlogin

# Switch to developer to install nvm, Node and global npm packages
USER developer
WORKDIR /home/developer

# nvm — the tag is checked against its known commit, since a tag can be moved
RUN git -c advice.detachedHead=false clone --quiet --depth 1 --branch v0.42.0 \
        https://github.com/nvm-sh/nvm.git "$NVM_DIR" \
    && test "$(git -C "$NVM_DIR" rev-parse HEAD)" = 2c3c81460220c3164d991cfcd68f130dc85e25e2 \
    && devbox-update node \
    && sudo rm -rf /var/lib/apt/lists/*

# Make nvm available in login shells (.profile, loaded by SSH sessions) and in
# interactive ones (.bashrc), then show the persistent tmux session picker on
# SSH login
RUN for file in .profile .bashrc; do \
        printf '\nexport NVM_DIR="$HOME/.nvm"\n[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"\n' >> "$file"; \
    done \
    && echo 'if [ -n "$SSH_CONNECTION" ] && [ -z "$TMUX" ]; then exec tmux-menu; fi' >> .profile

# SSH configuration requires root
USER root
COPY --chmod=644 sshd-devbox.conf /etc/ssh/sshd_config.d/10-devbox.conf
COPY --chmod=755 tmux-menu devbox-entrypoint devbox-setup devbox-check /usr/local/bin/
COPY --chmod=644 VERSION /usr/local/bin/devbox-version
RUN mkdir -p /var/run/sshd /usr/local/share/devbox \
    && install -d -m 700 -o root -g root /etc/ssh/host_keys \
    && install -d -m 700 -o developer -g developer /home/developer/.ssh /home/developer/persist \
    && install -d -m 755 -o developer -g developer /var/lib/devbox

# What the image ships, so devbox-check can tell what was added later
RUN apt-mark showmanual | LC_ALL=C sort > /usr/local/share/devbox/apt.list \
    && find /home/developer -mindepth 1 -maxdepth 1 > /usr/local/share/devbox/home.list

LABEL org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="https://github.com/henricos/devbox"

EXPOSE 22
# Creates the SSH host keys, grants developer access to a mounted docker.sock and
# starts the first tool update, then execs sshd
ENTRYPOINT ["/usr/local/bin/devbox-entrypoint"]
