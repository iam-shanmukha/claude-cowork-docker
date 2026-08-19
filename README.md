# claude-cowork-docker

Run **Claude Desktop** — Chat, Cowork, and Claude Code — on Linux distributions
too old to install it natively, in a container, rendered on your normal desktop
like a locally installed app.

Anthropic's `.deb` requires `libc6 >= 2.34` and officially supports Ubuntu 22.04+
or Debian 12+. On Ubuntu 20.04 (glibc 2.31) the package cannot be installed at
all. This builds an Ubuntu 24.04 image, installs the official package inside it,
and wires up the host's X display, GPU, and KVM so the app behaves like a native
install rather than a toy in a box.

> Unofficial community project, not affiliated with or endorsed by Anthropic.
> It installs the official package from Anthropic's apt repository, unmodified.

## Requirements

- Docker
- An X11 session (`$DISPLAY` set). Under Wayland, run it through XWayland.
- `x86_64` or `arm64`
- Optional: `nvidia-container-toolkit`, if your X server renders through NVIDIA
- Optional: `/dev/kvm`, for Cowork's VM sandbox

## Quick start

```bash
git clone https://github.com/iam-shanmukha/claude-cowork-docker
cd claude-cowork-docker
./cowork          # builds on first run, then launches
```

Then sign in with your Anthropic account. Add an alias to make it a normal
command:

```bash
echo "alias cowork='$PWD/cowork'" >> ~/.zshrc   # or ~/.bashrc
```

```bash
cowork            # launch
cowork shell      # a shell inside the container, for debugging
cowork build      # rebuild the image
cowork update     # rebuild from scratch, picking up a new claude-desktop release
```

The app is installed from Anthropic's apt repository, and the signing key is
verified against the published fingerprint
`31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE` during the build. `cowork update` is
how you take a new version — the in-app updater does not work on Linux.

## How the pieces fit

Each of these was a hard failure during development, not a precaution.

**GUI.** The host's X socket (`/tmp/.X11-unix`) is bind-mounted, and the launcher
hands the container an X cookie for the current `$DISPLAY` with the hostname
field wildcarded, so it validates under the container's own hostname. No
`xhost +` required, though `COWORK_XHOST=1` is there as a fallback.

**Seccomp.** Docker's default seccomp profile blocks the namespace calls
Chromium's zygote makes, so the app dies at startup with
`Failed to move to new namespace: ... errno = Operation not permitted`. The
launcher runs with `seccomp=unconfined`, which keeps Chromium's *own* sandbox
working — a better trade than the usual `--no-sandbox` advice. Set
`COWORK_SECCOMP_DEFAULT=1` to restore the profile, in which case you will also
need `COWORK_NO_SANDBOX=1`.

**GPU.** Passing `/dev/dri` is enough for an all-Mesa host. If your X server
renders through NVIDIA it is not: the container also needs the matching driver
userspace, which `nvidia-container-toolkit` injects via `--gpus all`. The
capability set matters — the default `utility,compute` contains no GL at all, so
the launcher asks for `graphics,display,compute,utility`. Without this you get
`eglInitialize ... EGL_NOT_INITIALIZED` and a silent fall back to llvmpipe
software rendering, which works but burns CPU. Detection is automatic.

**Cowork's sandbox.** Cowork runs agent sessions in a micro-VM — the package
ships `cowork-linux-helper`, a `smol-bin.x64.img` disk image, and its own
`virtiofsd`. The container gets `/dev/kvm` and `/dev/fuse`, and the user joins
the host's `kvm` group, so that VM is hardware-accelerated instead of emulated.

**Login persistence.** Electron encrypts the stored session token through
libsecret, so the entrypoint starts a session D-Bus and an unlocked
gnome-keyring. Without it you re-authenticate on every launch. If the keyring
misbehaves, `COWORK_PASSWORD_STORE=basic` sidesteps it.

**Shared memory.** Chromium crashes on Docker's default 64 MB `/dev/shm`; the
launcher asks for 2 GB.

## What is mounted

By default your whole home directory is bind-mounted at the same path:

| Host | Container | Notes |
|---|---|---|
| `$HOME` | `$HOME` | Projects, `~/.claude`, `~/.ssh`, dotfiles — all of it. |
| `$COWORK_STATE/keyrings` | `~/.local/share/keyrings` | Shadowed, see below. |

Because the path is identical inside and out, any path the app prints means the
same thing on the host, and the app writes to `~/.config/Claude` exactly like a
native install would. Your existing `~/.claude` comes along, so your agents,
rules, commands, and settings apply inside too.

**The keyring is the one exception.** Your host most likely has a real,
password-protected GNOME login keyring in `~/.local/share/keyrings`. The
container runs its own keyring with an empty password so Electron's safeStorage
works unattended, and pointing that at your real keyring would mean a container
process trying to unlock — and possibly rewrite — the keyring holding your
actual secrets. That one directory is shadowed by a container-private copy.

### What this costs

Mounting the full home means anything in the container — including Claude Code
inside Cowork — has read/write access to everything you own: `~/.ssh` private
keys, browser profiles, shell history, credentials.

**This container is a compatibility shim to get around an old glibc, not a
security boundary.** It grants the app the same access a native install would
have, which is the point, but do not mistake it for isolation.

If you want less, give the container a home of its own and mount only what it
needs:

```bash
export COWORK_HOME=~/.claude-cowork/home
export COWORK_PROJECTS="$HOME/code $HOME/work"
cowork
```

## Environment knobs

| Variable | Default | Effect |
|---|---|---|
| `COWORK_HOME` | `$HOME` | Directory mounted as the container's home. |
| `COWORK_PROJECTS` | – | Space-separated dirs to mount at the same path. |
| `COWORK_MOUNTS` | – | Extra raw mounts, e.g. `"/data:/data /srv:/srv:ro"`. |
| `COWORK_GPU` | `auto` | `on` / `off`. |
| `COWORK_DISABLE_GPU` | `0` | Force software rendering in Electron. |
| `COWORK_NO_SANDBOX` | `0` | Last resort if the Chromium sandbox will not start. |
| `COWORK_SECCOMP_DEFAULT` | `0` | Restore Docker's seccomp profile. |
| `COWORK_PRIVILEGED_FS` | `0` | Adds `SYS_ADMIN`; try it if virtiofsd cannot mount. |
| `COWORK_SYSTEM_DBUS` | `0` | Mount the host system bus, silencing the D-Bus warnings below. |
| `COWORK_PASSWORD_STORE` | `gnome-libsecret` | `basic` stores the token without a keyring. |
| `COWORK_XHOST` | `0` | Use `xhost +local:` instead of an X cookie. |
| `COWORK_SHM` | `2g` | Chromium crashes on Docker's default 64 MB. |
| `COWORK_STATE` | `~/.claude-cowork` | Where container-side state lives. |
| `COWORK_IMAGE` | `claude-cowork:latest` | Image tag. |
| `COWORK_NAME` | `claude-cowork` | Container name. |

## Troubleshooting

**`Failed to connect to socket /run/dbus/system_bus_socket`** on every launch is
harmless: the container has a session bus but no system bus, which only carries
power and network state. `COWORK_SYSTEM_DBUS=1` silences it by mounting the
host's, at the cost of exposing host system services to the container.

**Blank or black window** usually means GL trouble. Try `COWORK_DISABLE_GPU=1`.

**`Failed to move to new namespace`** means seccomp is still restricting the
container. Check that your Docker supports `--security-opt seccomp=unconfined`,
or fall back to `COWORK_NO_SANDBOX=1`.

**`could not read an X cookie`** means `xauth` could not find one for your
`$DISPLAY`. Check `$XAUTHORITY`, or use `COWORK_XHOST=1`.

**Slow Cowork sessions** point at a missing `/dev/kvm` — the launcher warns when
it cannot find one, and the VM falls back to software emulation.

## Limits

Per Anthropic's docs, the Linux beta has no Computer Use and no dictation.
Running in a container does not change that. The app sees the container's
filesystem: your home directory is fully present, but paths outside it are not
unless you mount them.

## License

MIT. Claude and Anthropic are trademarks of Anthropic PBC; this project is not
affiliated with them and redistributes no Anthropic software — the image is
built from their official apt repository at build time.
