#!/bin/sh
# Run only on a disposable Linux CI runner with Docker and an isolated HOME.
# Requires this revision's built BaoCode daemons in BAOCODE_REMOTE_SERVER_DIR.
set -eu
test "${GITHUB_ACTIONS:-}" = true
test -n "${BAOCODE_REMOTE_SERVER_DIR:-}"
test -s "$BAOCODE_REMOTE_SERVER_DIR/baocode-server-linux-x64"
test -s "$BAOCODE_REMOTE_SERVER_DIR/VERSION"

tmp=$(mktemp -d "${RUNNER_TEMP:?}/baocode-codex-ssh.XXXXXX")
name="bao-codex-ssh-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
image="$name:fixture"
container=''
cleanup() {
  if [ -n "$container" ]; then docker rm -f "$container" >/dev/null 2>&1 || :; fi
  docker image rm "$image" >/dev/null 2>&1 || :
  rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir "$tmp/context" "$tmp/codex"
version=rust-v0.172.0-alpha.2
asset=codex-x86_64-unknown-linux-musl.tar.gz
curl --fail --silent --show-error --location --retry 2 --max-time 180 \
  "https://github.com/openai/codex/releases/download/$version/$asset" \
  --output "$tmp/codex.tar.gz"
printf '%s  %s\n' 65a1b2a60fb8c4190d9be43bd895654e92e698afb2b37cab8b8ec77d8405289c "$tmp/codex.tar.gz" | sha256sum --check
tar -xzf "$tmp/codex.tar.gz" -C "$tmp/codex"
codex=$(find "$tmp/codex" -type f \( -name codex-x86_64-unknown-linux-musl -o -name codex \) -print -quit)
test -n "$codex"
install -m 0755 "$codex" "$tmp/context/codex"

# No private key is added to the image. Both this host and its only client's
# ephemeral identities are generated here; the client trusts only this key.
ssh-keygen -q -t ed25519 -N '' -f "$tmp/host_key"
ssh-keygen -q -t ed25519 -N '' -f "$tmp/client_key"
cp "$tmp/client_key.pub" "$tmp/context/authorized_keys"
cat > "$tmp/context/Dockerfile" <<'DOCKER'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server \
 && rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_* \
 && useradd -m -s /bin/bash tester \
 && install -d -m 0755 /run/sshd \
 && install -d -m 0700 -o tester -g tester /home/tester/.ssh '/home/tester/project smoke'
COPY --chown=tester:tester --chmod=0600 authorized_keys /home/tester/.ssh/authorized_keys
COPY --chmod=0755 codex /usr/local/bin/codex
RUN printf '%s\n' 'HostKey /etc/ssh/fixture_host_key' 'AllowUsers tester' \
 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'PubkeyAuthentication yes' \
 'PermitRootLogin no' 'AllowTcpForwarding local' 'PermitTunnel no' 'X11Forwarding no' \
 'PermitUserEnvironment no' 'UsePAM yes' > /etc/ssh/sshd_config
CMD ["/usr/sbin/sshd", "-D", "-e"]
DOCKER
docker build -q --tag "$image" "$tmp/context"
container=$(docker create --name "$name" --publish 127.0.0.1::22 "$image")
docker cp "$tmp/host_key" "$container:/etc/ssh/fixture_host_key"
docker start "$container" >/dev/null
port=$(docker port "$container" 22/tcp)
case "$port" in 127.0.0.1:*) port=${port#127.0.0.1:} ;; *) exit 1 ;; esac
key=$(cut -d' ' -f1-2 "$tmp/host_key.pub")
printf '[127.0.0.1]:%s %s\n' "$port" "$key" > "$tmp/known_hosts"

# Make one ordinary authenticated readiness connection before starting Flutter.
i=0
until ssh -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes \
  -o "UserKnownHostsFile=$tmp/known_hosts" -o GlobalKnownHostsFile=/dev/null \
  -o StrictHostKeyChecking=yes -o ConnectTimeout=2 -i "$tmp/client_key" \
  -p "$port" tester@127.0.0.1 true; do
  i=$((i + 1))
  if [ "$i" -ge 10 ]; then docker logs "$container"; exit 1; fi
  sleep 1
done
BAOCODE_CODEX_SSH_FIXTURE="$tmp" BAOCODE_CODEX_SSH_PORT="$port" \
  flutter test test/remote/codex_ssh_smoke_test.dart
