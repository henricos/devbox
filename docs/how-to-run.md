# How to run the image

High-level guidance on what needs to be prepared to start the container. `compose.example.yml` is the deployment reference.

## Volumes

| Volume | Required | Description |
|---|---|---|
| `.ssh` → `/home/developer/.ssh` | yes | A single directory for two purposes: inbound SSH (`authorized_keys`) and outbound SSH (own key for GitHub: `id_github` + `config`). Must be owned by UID 1000 with strict permissions (directory `700`, files `600`) — sshd refuses the connection if they are more open than that. |
| `github` → `/home/developer/github` | yes | Your code repositories. |
| `ssh-host-keys` → `/etc/ssh/host_keys` | yes | The server's SSH identity. The image ships no host key; the entrypoint generates them on the first start and keeps them here. Without this volume the container still works, but SSH clients report a changed host key after every recreation. |
| `persist` → `/home/developer/persist` | recommended | Anything of yours that must survive an image update and has no other volume. The directory must be owned by UID 1000. |
| `.claude` → `/home/developer/.claude` | optional | AI tool state (session, config, memory, logs) written at runtime by Claude Code. Its `~/.claude.json` lives outside this directory and is reset on a recreation, so project trust and first-run prompts come back. Mount it so this state survives container recreations instead of resetting each time. Add similar mounts for other AI tools you install manually. |
| `docker.sock` → `/var/run/docker.sock` | optional | Access to the host's Docker daemon, equivalent to root on the machine. Only mount it if you need the container to build or run containers. On startup, the entrypoint reads the socket's GID and adds `developer` to a group with that GID (creating `docker-host` if none exists), so `docker` works without `sudo`. If the socket is owned by GID 0, it is left alone and `sudo docker` is required. |

## Environment variables

None is required. They are made available to every SSH session as well.

| Variable | Description |
|---|---|
| `DEVBOX_AUTO_UPDATE` | `true` (default) runs `devbox-update` once, in the background, when the container is created. Any other value turns it off. |
| `DEVBOX_EXTRAS` | Comma-separated tools that `devbox-update` installs and keeps updated although the image does not ship them. Known values: `claude-code` and `stealth` (Camoufox and Patchright, in `~/.local/share/stealth/.venv`; a large download of browsers). |
| `DEVBOX_SETUP_SCRIPT` | Absolute path, inside the container, of your own setup script. It must live in a volume, such as a repository in `~/github`. Compose does not expand `~`. |

## Preparing the `.ssh` volume (first access)

```bash
mkdir -p /opt/devbox/.ssh

# inbound: generate a key pair and put the public key in authorized_keys
ssh-keygen -t ed25519 -f /tmp/id_devbox -C devbox
cp /tmp/id_devbox.pub /opt/devbox/.ssh/authorized_keys

# outbound: the container's own key for GitHub
ssh-keygen -t ed25519 -f /opt/devbox/.ssh/id_github -C devbox-github
cat > /opt/devbox/.ssh/config <<'EOF'
Host github.com
  IdentityFile ~/.ssh/id_github
  IdentitiesOnly yes
EOF
# register id_github.pub at github.com/settings/keys, then:

chown -R 1000:1000 /opt/devbox/.ssh && chmod 700 /opt/devbox/.ssh
chmod 600 /opt/devbox/.ssh/authorized_keys /opt/devbox/.ssh/id_github /opt/devbox/.ssh/config
```

Transfer the generated private key (`/tmp/id_devbox`) to your machine before starting the container — it does not stay in the volume.

## Starting and connecting

```bash
cp compose.example.yml compose.yml   # adjust the volume paths
docker compose up -d
ssh -p 2222 developer@<host>         # or configure a Host in your ~/.ssh/config
```

On login, the container offers a picker for up to 8 persistent tmux sessions (`term-01`..`term-08`), one line each:

```
  1 * my-api        claude  feat/login - Fix the token refresh  now
  2   my-site       bash    main                                3d
  3   free
```

The columns are the folder, the running program, the git branch and the time since the last activity. The terminal title is added after the branch only when it differs from the folder; Claude Code, for one, writes the subject of the conversation there. `*` marks a session open in another terminal. On a narrow screen the less important columns are cut first, so a line never wraps. Color is used only when the terminal type sent by the SSH client supports it, and `NO_COLOR=1` turns it off.

## Keeping the tools up to date

`devbox-update` updates the system packages, yq, sops, uv, yt-dlp, Node (within its major version), Playwright and the entries of `DEVBOX_EXTRAS`. excalirender is pinned to one version, because projects depend on it. It can also update only some of them (`devbox-update --help`).

- **On a recreation** it runs by itself, in the background, after SSH is up. The log is at `/var/lib/devbox/update.log`, and the session picker shows the result. If it fails, it is tried again on the next start, until it succeeds once.
- **On a restart** it does not run. After the first success, it only runs when you call it.
- Updates live inside the container: they survive a restart, but a recreation goes back to the versions of the image, which is why it runs again.
- An updated `sshd` only takes effect after the container restarts.

Downloads are verified: apt packages by the signature of their repository, yq, sops and excalirender by SHA-256, and npm and stealth packages are only installed 3 days after being published.

## Updating the image

1. `devbox-check` lists what would be lost: files in the home outside every volume, `/tmp` (pointing out documents and git repositories), packages installed by hand and running tmux sessions. Move what matters to `~/persist`.
2. Pull the new image and recreate the container.
3. Connect, and run `devbox-setup` if you use a setup script (the picker reminds you with `s`).

## Basic verification

- `ssh -T git@github.com` — outbound key registered on GitHub.
- `gh auth status` — GitHub CLI authentication.
- `ls ~/github` — projects volume mounted.
- `docker ps` (only with `docker.sock` enabled) — access to the host daemon.

## AI tools

None come pre-installed. Install them manually after the first access, or list the supported ones in `DEVBOX_EXTRAS`.
