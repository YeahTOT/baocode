#!/usr/bin/env bash
# Run only against a disposable loopback Docker fixture, never a real host.
set -euo pipefail
fixture="$(mktemp -d)"
chmod 700 "$fixture"
container=''
cleanup() {
  if [[ -n "$container" ]]; then docker rm -f "$container" >/dev/null; fi
  rm -rf "$fixture"
}
trap cleanup EXIT
binary="$(realpath "$1")"
ssh-keygen -q -t ed25519 -N '' -f "$fixture/key"
cat > "$fixture/Dockerfile" <<'DOCKER'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* && mkdir -p /run/sshd \
    && useradd -m -s /bin/bash tester && mkdir -p /home/tester/.ssh '/home/tester/codex project' \
    && chmod 700 /home/tester/.ssh && rm -f /etc/ssh/ssh_host_*
COPY key.pub /home/tester/.ssh/authorized_keys
RUN chmod 600 /home/tester/.ssh/authorized_keys \
    && chown -R tester:tester /home/tester
CMD ["/bin/sh","-c","ssh-keygen -A && exec /usr/sbin/sshd -De -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o PermitRootLogin=no"]
DOCKER
# Never include the throwaway private key in the Docker build context.
printf '%s\n' key > "$fixture/.dockerignore"
docker build -q -t baocode-codex-direct-e2e "$fixture"
container="$(docker run -d -p 127.0.0.1::22 baocode-codex-direct-e2e)"
port="$(docker port "$container" 22/tcp | sed 's/^127\.0\.0\.1://')"
[[ "$port" =~ ^[0-9]+$ ]]
for _ in {1..30}; do
  if docker exec "$container" test -s /etc/ssh/ssh_host_ed25519_key.pub; then break; fi
  sleep 1
done
public="$(docker exec "$container" cat /etc/ssh/ssh_host_ed25519_key.pub | awk '{print $1 " " $2}')"
echo "[127.0.0.1]:$port $public" > "$fixture/known_hosts"
ssh -F /dev/null -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$fixture/known_hosts" -i "$fixture/key" -p "$port" tester@127.0.0.1 true
BAOCODE_CODEX_SSH_FIXTURE="$fixture" \
BAOCODE_CODEX_SSH_PORT="$port" \
BAOCODE_REMOTE_SERVER_DIR="$(dirname "$binary")" \
flutter test test/remote/codex_direct_ssh_test.dart
