<div align="center">

# devbox

Your development environment on a server, always on and one SSH connection away.

[![Build](https://github.com/henricos/devbox/actions/workflows/release-ghcr.yml/badge.svg)](https://github.com/henricos/devbox/actions/workflows/release-ghcr.yml)
[![Version](https://img.shields.io/github/v/release/henricos/devbox)](https://github.com/henricos/devbox/releases)
[![Image size](https://ghcr-badge.egpl.dev/henricos/devbox/size)](https://github.com/henricos/devbox/pkgs/container/devbox)
[![License](https://img.shields.io/github/license/henricos/devbox)](LICENSE)

</div>

devbox is a Docker image that turns any Linux host, such as a homelab server, into a personal development workstation. It ships the everyday tools, keeps your terminal sessions running after you disconnect, and separates what is disposable (the container) from what is yours (the volumes).

## Problems it solves

| Problem | How devbox handles it |
|---|---|
| Work stops when the laptop closes or the connection drops | 8 persistent tmux sessions, offered on every SSH login, with what is running in each one |
| Every machine needs the same tools installed again | One image with the tools ready, reachable from any device with an SSH client |
| Updating the environment risks losing files | What matters lives in volumes; `devbox-check` lists what a recreation would discard |
| Tools get old between image releases | `devbox-update` updates them in place, with verified downloads |
| Personal setup does not belong in a public image | `devbox-setup` runs your own script, kept in your own repository |
| Coding agents need a machine that stays on | They run in a tmux session on the server; none is preinstalled, you choose |

## Quick start

Needs a `linux/amd64` host with Docker Compose.

```bash
curl -fsSL -o compose.yml https://raw.githubusercontent.com/henricos/devbox/main/compose.example.yml
# edit compose.yml: adjust the volume paths for your host
# prepare the .ssh volume with your public key (see the guide below)
docker compose up -d
ssh -p 2222 developer@<host>
```

Access is by SSH key only, so the `.ssh` volume must be ready before the first start: follow [how to run the image](docs/how-to-run.md#preparing-the-ssh-volume-first-access).

## Included tools

| Category | Tools |
|---|---|
| Shell and system | bash, tmux, htop, nano, curl, wget, sudo |
| Version control | git, gh (GitHub CLI) |
| Node.js | Node 24 LTS, npm, nvm |
| Python | Python 3.12, pip, venv, uv |
| Build | build-essential (gcc, g++, make) |
| Containers | docker CLI, with Compose and Buildx (uses the host's daemon, opt-in) |
| Database | psql (Postgres client) |
| Data | jq, yq, bc |
| Secrets | age, sops |
| Cloud | az (Azure CLI), cloudflared |
| Media | ffmpeg, yt-dlp, excalirender (Excalidraw to image) |
| Browser automation | playwright, playwright-cli, Chromium, xvfb |

Installed only if you ask, through `DEVBOX_EXTRAS`:

| Extra | What it adds |
|---|---|
| `claude-code` | Claude Code |
| `stealth` | Camoufox and Patchright, browsers for sites that refuse a plain headless one |

## Commands

| Command | What it does |
|---|---|
| `tmux-menu` | Opens on SSH login: pick, resume or start one of the 8 sessions |
| `devbox-check` | Lists what a recreation would discard. Run it before updating the image |
| `devbox-update` | Updates the tools in place. Runs by itself once in each new container, then only when you call it |
| `devbox-setup` | Runs your own setup script, set in `DEVBOX_SETUP_SCRIPT` |

## How it works

**The container is disposable, the volumes are not.** Recreating the container gives you a clean home every time. Only what is in a volume stays:

| Path in the container | What it keeps |
|---|---|
| `~/.ssh` | Your access key and the keys used to reach GitHub and other hosts |
| `~/github` | Your repositories |
| `~/persist` | Anything else of yours that must survive |
| `/etc/ssh/host_keys` | The server's SSH identity, generated on the first start |
| `~/.claude` (optional) | Claude Code settings, credentials and history |

**Updating the image** is three steps: run `devbox-check`, pull and recreate the container, then run `devbox-setup` if you use one.

## Security

- SSH accepts only the `developer` user, with a key. Root and password logins are refused.
- The image contains no SSH host keys: each installation generates its own.
- `developer` has passwordless `sudo`. This is a single-user workstation, so whoever holds the SSH key owns the container.
- Mounting `docker.sock` is optional and equivalent to giving root on the host.
- The published image is scanned for vulnerabilities every week.

## Documentation

- [How to run the image](docs/how-to-run.md): volumes, environment variables, SSH keys and updates.
- [Testing](docs/testing.md): what the smoke test and the weekly scan validate.
- [Release guide](docs/release.md): how a new version is published to GHCR.

## License

See [LICENSE](LICENSE).
