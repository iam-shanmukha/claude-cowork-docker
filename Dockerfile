# Claude Desktop (Chat + Cowork + Claude Code) on Ubuntu 24.04.
# Exists because the .deb requires libc6 >= 2.34 and Ubuntu 20.04 ships 2.31.
FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive
ARG NODE_MAJOR=24

# Host identity, so bind-mounted files keep the right ownership and the
# container user can reach /dev/kvm and /dev/dri.
ARG HOST_USER=user
ARG HOST_UID=1000
ARG HOST_GID=1000
ARG KVM_GID=108
ARG VIDEO_GID=44
ARG RENDER_GID=109

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# --- Anthropic apt repository -------------------------------------------------
# Key fingerprint is verified against the one published in the install docs.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg \
    && curl -fsSLo /usr/share/keyrings/claude-desktop-archive-keyring.asc \
        https://downloads.claude.ai/claude-desktop/key.asc \
    && gpg --show-keys --with-colons /usr/share/keyrings/claude-desktop-archive-keyring.asc \
        | grep -q '^fpr:::::::::31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE:' \
    && echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" \
        > /etc/apt/sources.list.d/claude-desktop.list \
    && rm -rf /var/lib/apt/lists/*

# --- Claude Desktop + everything it needs to render and sandbox ---------------
# Recommends are installed on purpose: qemu-system-x86 / ovmf / virtiofsd back
# Cowork's VM sandbox, and gnome-keyring backs Electron's safeStorage.
RUN apt-get update && apt-get install -y \
        claude-desktop \
        gnome-keyring libsecret-1-0 dbus-x11 \
        xdg-desktop-portal xdg-desktop-portal-gtk \
        libgl1-mesa-dri libglx-mesa0 libegl1 libegl-mesa0 libgles2 libglvnd0 \
        mesa-va-drivers libvulkan1 libcanberra-gtk3-module \
        fonts-liberation fonts-dejavu-core fonts-noto-color-emoji \
        locales tzdata \
    && rm -rf /var/lib/apt/lists/*

# --- Developer tooling for whatever Cowork ends up running --------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        git openssh-client ripgrep jq less nano vim-tiny \
        python3 python3-venv python3-pip pipx \
        build-essential unzip zip rsync procps \
    && curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

RUN sed -i '/en_US.UTF-8/s/^# //' /etc/locale.gen && locale-gen
ENV LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# --- User matching the host ---------------------------------------------------
# Ubuntu 24.04 ships an "ubuntu" user already holding uid 1000.
RUN if id -u ubuntu >/dev/null 2>&1; then userdel -r ubuntu 2>/dev/null || true; fi \
    && groupadd -g "${HOST_GID}" "${HOST_USER}" 2>/dev/null || true \
    && useradd -m -u "${HOST_UID}" -g "${HOST_GID}" -s /bin/bash "${HOST_USER}" \
    && for spec in "kvm:${KVM_GID}" "video:${VIDEO_GID}" "render:${RENDER_GID}"; do \
         name="${spec%%:*}"; gid="${spec##*:}"; \
         if getent group "${name}" >/dev/null; then groupmod -g "${gid}" "${name}"; \
         else groupadd -g "${gid}" "${name}"; fi; \
         usermod -aG "${name}" "${HOST_USER}"; \
       done

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENV HOME=/home/${HOST_USER} \
    XDG_RUNTIME_DIR=/run/user/${HOST_UID} \
    ELECTRON_IS_DEV=0 \
    CHROME_DEVEL_SANDBOX=/usr/lib/claude-desktop/chrome-sandbox

USER ${HOST_USER}
WORKDIR ${HOME}
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
