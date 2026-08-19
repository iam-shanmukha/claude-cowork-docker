#!/usr/bin/env bash
# Brings up the per-session bits Electron expects from a desktop login:
# an XDG runtime dir, a session D-Bus, and an unlocked secret service.
set -euo pipefail

log() { printf '[cowork] %s\n' "$*" >&2; }

# --- XDG runtime dir ----------------------------------------------------------
: "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
export XDG_RUNTIME_DIR
if ! mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null; then
    # Not $HOME: that is the host's real home directory now.
    XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
    mkdir -p "$XDG_RUNTIME_DIR"
    export XDG_RUNTIME_DIR
fi
chmod 700 "$XDG_RUNTIME_DIR"

# --- Session D-Bus ------------------------------------------------------------
if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    eval "$(dbus-launch --sh-syntax)"
    export DBUS_SESSION_BUS_ADDRESS DBUS_SESSION_BUS_PID
    log "started session bus at $DBUS_SESSION_BUS_ADDRESS"
fi

# --- Secret service -----------------------------------------------------------
# Electron's safeStorage encrypts the stored login token through libsecret.
# Without a running secret service the app re-prompts for login every start.
PASSWORD_STORE="${COWORK_PASSWORD_STORE:-gnome-libsecret}"
if [[ "$PASSWORD_STORE" == "gnome-libsecret" ]]; then
    keyring_dir="$HOME/.local/share/keyrings"
    mkdir -p "$keyring_dir"
    [[ -f "$keyring_dir/default" ]] || printf 'login' > "$keyring_dir/default"
    # Empty password: the keyring file lives in the persistent volume, and the
    # container is already scoped to this user's own data.
    if keyring_env="$(printf '\n' | gnome-keyring-daemon --unlock --components=secrets 2>/dev/null)"; then
        while IFS= read -r line; do
            [[ "$line" == *=* ]] && export "${line?}"
        done <<< "$keyring_env"
        log "secret service ready"
    else
        log "gnome-keyring failed to unlock; falling back to --password-store=basic"
        PASSWORD_STORE=basic
    fi
fi

# --- Electron flags -----------------------------------------------------------
args=("--password-store=$PASSWORD_STORE")

# The Chromium sandbox needs unprivileged user namespaces. They are enabled on
# this host, but seccomp or a hardened kernel can still block them.
if [[ "${COWORK_NO_SANDBOX:-0}" == "1" ]]; then
    args+=(--no-sandbox)
    log "WARNING: Chromium sandbox disabled"
fi

if [[ "${COWORK_DISABLE_GPU:-0}" == "1" ]]; then
    args+=(--disable-gpu --disable-gpu-compositing)
    log "GPU acceleration disabled"
fi

[[ -n "${COWORK_ELECTRON_ARGS:-}" ]] && read -r -a extra <<< "$COWORK_ELECTRON_ARGS" && args+=("${extra[@]}")

# A bare shell is handy for debugging the image.
if [[ "${1:-}" == "shell" ]]; then
    shift
    exec /bin/bash "$@"
fi

log "launching claude-desktop ${args[*]} $*"
exec claude-desktop "${args[@]}" "$@"
