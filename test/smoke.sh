#!/bin/bash
# Independent groups of checks run in parallel, each on its own container. Pass
# --no-build to reuse an image already built with the devbox:smoke tag.
set -eu

cd "$(dirname "$0")/.."

readonly IMAGE_TAG="devbox:smoke"
readonly PREFIX="devbox-smoke-$$"
readonly DOCKER_SOCKET="/var/run/docker.sock"
WORK_DIR="$(mktemp -d)"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
pass() { printf '  OK  %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; }

cleanup() {
    docker ps -aq --filter "name=^$PREFIX" | xargs -r docker rm -f >/dev/null 2>&1 || true
    docker volume ls -q --filter "name=^$PREFIX" | xargs -r docker volume rm >/dev/null 2>&1 || true
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# check <description> <command...>
check() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

# in_container <container> <user> <shell command>
in_container() { docker exec -u "$2" "$1" bash -lc "$3"; }

wait_for() {
    local seconds="$1"
    shift
    for _ in $(seq 1 "$((seconds * 2))"); do
        if "$@" >/dev/null 2>&1; then return 0; fi
        sleep 0.5
    done
    return 1
}

test_tools() {
    local name="$PREFIX-tools" mounts=() gid tool
    [ ! -S "$DOCKER_SOCKET" ] || mounts=(-v "$DOCKER_SOCKET:$DOCKER_SOCKET")
    docker run -d --name "$name" -e DEVBOX_AUTO_UPDATE=false "${mounts[@]}" "$IMAGE_TAG" >/dev/null
    wait_for 15 docker exec "$name" pgrep -x sshd || true

    check "developer user exists with UID 1000" [ "$(docker exec "$name" id -u developer)" = "1000" ]
    check "sshd running" docker exec "$name" pgrep -x sshd
    for tool in "python3 --version" "git --version" "gh --version" "docker --version" "jq --version" \
        "yq --version" "bc --version" "age --version" "sops --version" "tmux -V" "psql --version" \
        "uv --version" "yt-dlp --version" "ffmpeg -version" "ffprobe -version" "az version" "cloudflared --version" "excalirender --version" "npm --version" \
        "playwright --version" "playwright-cli --version"; do
        check "$tool" in_container "$name" developer "$tool"
    done
    check "node is on major 24" in_container "$name" developer '[[ "$(node --version)" == v24.* ]]'
    check "ffmpeg encodes H.264 video and AAC audio" in_container "$name" developer \
        'cd /tmp && ffmpeg -v error -y -f lavfi -i testsrc=d=1 -f lavfi -i sine=d=1 -c:v libx264 -c:a aac clip.mp4 && ffprobe -v error clip.mp4 && rm clip.mp4'
    check "Chromium opens a page" in_container "$name" developer \
        'cd /tmp && PLAYWRIGHT_MCP_BROWSER=chromium playwright-cli open "data:text/html,<title>ok</title>" && playwright-cli close'
    for tool in tmux-menu devbox-update devbox-setup devbox-check; do
        check "$tool present and executable" docker exec "$name" test -x "/usr/local/bin/$tool"
    done
    check "devbox-version matches VERSION file" \
        [ "$(docker exec "$name" cat /usr/local/bin/devbox-version)" = "$(cat VERSION)" ]
    check "developer has passwordless sudo" in_container "$name" developer "sudo -n true"
    check "developer has .hushlogin" in_container "$name" developer "test -f ~/.hushlogin"
    check "no AI application preinstalled" in_container "$name" developer "! command -v claude"
    check "auto update honours DEVBOX_AUTO_UPDATE=false" docker exec "$name" test ! -e /var/lib/devbox/update.log

    docker exec -u developer "$name" bash -c 'echo x > ~/left-behind; mkdir -p ~/dir-left ~/.config/tool-left && echo x | tee ~/dir-left/f ~/.config/tool-left/f'
    check "devbox-check lists what was added to the home" in_container "$name" developer \
        'out="$(devbox-check)"; grep -q left-behind <<< "$out" && grep -q "\.config/tool-left" <<< "$out" && grep -q dir-left <<< "$out" && ! grep -q hushlogin <<< "$out"'

    docker exec -u developer "$name" bash -c 'git init -q /tmp/a/b/clone && cd /tmp/a/b/clone && git remote add origin https://user:secret@example.com/x.git && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m t && touch new'
    check "devbox-check runs without warnings" in_container "$name" developer \
        '[ -z "$(devbox-check 2>&1 >/dev/null)" ]'
    check "devbox-check lists git repositories in /tmp" in_container "$name" developer \
        'devbox-check | grep -qF "/tmp/a/b/clone (https://example.com/x.git, 1 unpushed commits, uncommitted changes)"'

    # Only meaningful when the host exposes the socket at the standard path with
    # a non-root group (Docker Desktop hands it over as root:root, which the
    # entrypoint deliberately leaves alone)
    gid="$(docker exec "$name" stat -c '%g' "$DOCKER_SOCKET" 2>/dev/null || echo 0)"
    if [ "$gid" != "0" ]; then
        check "developer can reach mounted docker.sock" in_container "$name" developer "docker ps"
    else
        log "Skipping docker.sock check (socket not mounted or owned by GID 0)"
    fi
}

test_ssh() {
    local name="$PREFIX-ssh" port key="$WORK_DIR/id" first second
    local run=(docker run -d --name "$name" -e DEVBOX_AUTO_UPDATE=false -e DEVBOX_SETUP_SCRIPT=/tmp/my-setup
        -v "$PREFIX-keys:/etc/ssh/host_keys"
        -p 127.0.0.1::22 "$IMAGE_TAG")

    check "image contains no SSH host key" docker run --rm --entrypoint bash "$IMAGE_TAG" -c \
        '! find /etc/ssh -name "ssh_host_*" | grep -q .'
    # The final filesystem hides files deleted by a later layer; the layers do not
    check "no layer of the image contains an SSH host key" no_host_key_in_layers

    ssh-keygen -q -t ed25519 -N "" -f "$key"
    start_ssh() {
        "${run[@]}" >/dev/null
        port="$(docker port "$name" 22/tcp | head -1 | cut -d: -f2)"
        for user in developer root; do
            docker exec -i "$name" bash -c "install -d -m 700 -o $user ~$user/.ssh; cat > ~$user/.ssh/authorized_keys; chown $user ~$user/.ssh/authorized_keys; chmod 600 ~$user/.ssh/authorized_keys" < "$key.pub"
        done
        wait_for 15 ssh_as developer true || true
    }
    ssh_as() {
        local user="$1"
        shift
        ssh -n -i "$key" -p "$port" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR \
            -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$user@127.0.0.1" "$@"
    }
    fingerprint() { docker exec "$name" ssh-keygen -lf /etc/ssh/host_keys/ssh_host_ed25519_key.pub; }

    start_ssh
    check "developer logs in with a key" ssh_as developer true
    if ssh_as root true 2>/dev/null; then fail "root login refused"; else pass "root login refused"; fi
    check "password login and X11 forwarding disabled" docker exec "$name" bash -c \
        'c="$(sshd -T)"; grep -qx "passwordauthentication no" <<< "$c" && grep -qx "kbdinteractiveauthentication no" <<< "$c" && grep -qx "x11forwarding no" <<< "$c" && grep -qx "permitrootlogin no" <<< "$c"'
    check "Compose variables reach SSH sessions" \
        [ "$(ssh_as developer 'echo "$DEVBOX_SETUP_SCRIPT"')" = "/tmp/my-setup" ]

    check "devbox-setup reports a missing script" in_container "$name" developer '! devbox-setup'
    docker exec -u developer "$name" bash -c 'echo "echo ran > /tmp/setup-ran" > /tmp/my-setup'
    check "devbox-setup runs the configured script" in_container "$name" developer \
        'devbox-setup && grep -q ran /tmp/setup-ran && test -s /var/lib/devbox/setup-done'

    docker exec -u developer "$name" bash -lc \
        'cd /tmp && tmux new-session -d -s term-08 "printf \"\\033]0;subject of the session\\007\"; exec sleep 300"; sleep 1'
    check "tmux-menu describes a running session in one line" docker exec -u developer "$name" bash -lc \
        'out="$(TERM=dumb script -qec tmux-menu /dev/null < /dev/null)"; grep -Eq "^  8   tmp +sleep +subject of the session +now" <<< "$out" && grep -Eq "^  7   free" <<< "$out"'
    check "tmux-menu uses color only when the terminal supports it" docker exec -u developer "$name" bash -lc \
        'menu() { TERM="$1" script -qec tmux-menu /dev/null < /dev/null; }; menu xterm-256color | grep -qP "\x1b" && ! menu dumb | grep -qP "\x1b" && ! menu no-such-terminal | grep -qP "\x1b"'
    check "tmux-menu never wraps on a narrow terminal" docker exec -u developer "$name" bash -lc \
        'out="$(TERM=dumb script -qec "stty cols 40; tmux-menu" /dev/null < /dev/null | grep "^  [1-8] " | tr -d "\r")"; [ -n "$out" ] && ! grep -Eq ".{41}" <<< "$out"'

    first="$(fingerprint)"
    docker rm -f "$name" >/dev/null
    start_ssh
    second="$(fingerprint)"
    check "host key survives a recreation" [ "$first" = "$second" ]
    check "host key is unique per installation" [ "${first#*SHA256:}" != "$(docker run --rm --entrypoint bash "$IMAGE_TAG" -c \
        'ssh-keygen -q -t ed25519 -N "" -f /tmp/k; ssh-keygen -lf /tmp/k.pub' | sed 's/.*SHA256://')" ]
}

no_host_key_in_layers() {
    local layer
    mkdir -p "$WORK_DIR/image"
    docker save "$IMAGE_TAG" | tar -x -C "$WORK_DIR/image"
    find "$WORK_DIR/image/blobs" -type f -size +100c | while IFS= read -r layer; do
        if tar -tf "$layer" 2>/dev/null | grep -E '^etc/ssh/.*ssh_host_'; then echo "$layer" >> "$WORK_DIR/leaks"; fi
    done
    [ ! -s "$WORK_DIR/leaks" ]
}

test_update() {
    local name="$PREFIX-update"
    started() { docker logs "$name" 2>&1 | grep -c "updating tools in the background" || true; }
    docker run -d --name "$name" "$IMAGE_TAG" >/dev/null
    check "SSH is up before the update ends" wait_for 10 docker exec "$name" pgrep -x sshd
    check "first update starts on a new container" wait_for 10 docker exec "$name" test -e /var/lib/devbox/update-running
    check "a second update is refused while one runs" in_container "$name" developer '! devbox-update'
    if wait_for 400 docker exec "$name" bash -c 'test -e /var/lib/devbox/updated || test -e /var/lib/devbox/update-failed'; then
        check "first update succeeds" docker exec "$name" test -e /var/lib/devbox/updated
    else
        fail "first update finishes"
    fi
    docker exec "$name" test -e /var/lib/devbox/updated || docker exec "$name" tail -30 /var/lib/devbox/update.log
    check "node still on major 24 after the update" in_container "$name" developer '[[ "$(node --version)" == v24.* ]]'

    docker restart -t 2 "$name" >/dev/null
    wait_for 15 docker exec "$name" pgrep -x sshd || true
    sleep 2
    check "a restart does not update again" [ "$(started)" = "1" ]
    docker rm -f "$name" >/dev/null
    docker run -d --name "$name" "$IMAGE_TAG" >/dev/null
    check "a recreation updates again" wait_for 15 docker exec "$name" test -e /var/lib/devbox/update-running
}

if [ "${1:-}" != "--no-build" ]; then
    log "Building local image ($IMAGE_TAG)..."
    docker build -t "$IMAGE_TAG" .
fi

log "Validating (tools, ssh and update groups in parallel)..."
for group in tools ssh update; do
    ( set +e; "test_$group" ) > "$WORK_DIR/$group.log" 2>&1 &
done
wait

for group in tools ssh update; do
    echo "[$group]"
    cat "$WORK_DIR/$group.log"
done

echo
# A group that died early prints few lines, so each must also show its last check
if grep -q '^  FAIL' "$WORK_DIR"/*.log \
    || ! grep -q 'devbox-check lists' "$WORK_DIR/tools.log" \
    || ! grep -q 'host key is unique' "$WORK_DIR/ssh.log" \
    || ! grep -q 'a recreation updates again' "$WORK_DIR/update.log"; then
    log "Smoke test: failed — see checks above."
    exit 1
fi
log "Smoke test: all checks passed."
