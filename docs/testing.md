# Testing strategy

This repository has no application code: the artifact is the Docker image itself. There are no unit or integration tests in the traditional sense — functional validation happens against the built image, via a smoke test.

## Smoke test (`test/smoke.sh`)

Builds the image locally (tag `devbox:smoke`, without publishing; `--no-build` reuses it) and validates it in three groups that run in parallel, each on its own container:

- **tools**: the `developer` user (UID 1000, passwordless `sudo`, `.hushlogin`), every tool listed in the README answering to its version command, Node on the expected major, Chromium opening a page, the `devbox-*` commands, `devbox-version` matching `VERSION`, no AI application preinstalled, `devbox-check` reporting added files and git repositories in `/tmp`, and access to the host's `docker.sock` (skipped when the socket is absent or owned by GID 0, e.g. Docker Desktop);
- **ssh**: no SSH host key in the image nor in any of its layers, login with a key as `developer`, root login refused, password login and X11 forwarding disabled, Compose variables reaching the session, `devbox-setup`, the session description, color fallback and narrow layout of `tmux-menu`, and the host key surviving a recreation while being unique per installation;
- **update**: the first update running on a new container without delaying SSH, refusing a second concurrent run, not running again on a restart, and running again on a recreation. This group downloads real updates and needs internet access.

At the end, containers and volumes are removed, whatever the result.

## When to run it

Running `bash test/smoke.sh` is a mandatory precondition of the local gate of the release flow (`docs/release.md`, "Local gate" step). It can also be run at any time during development, without needing a GitHub Release or a GHCR publish — it only needs local Docker.

## Out of scope

The smoke test does not validate the other volumes, `DEVBOX_EXTRAS`, or the login of tools installed after the first boot.

## Weekly vulnerability scan

The `Vulnerability scan` workflow (`.github/workflows/scan.yml`) scans the published `latest` image every Monday and can be started by hand. It fails when a fix is available for a high or critical vulnerability in the system packages, or for a critical one in the other tools, which means it is time to publish a new image. High findings in the tools are left out because they sit in dependencies bundled by the vendors, present even in their latest releases. Kernel headers (`linux-libc-dev`) are ignored through `.github/trivy-ignore.rego`: they are not executed, and the container uses the host's kernel.
