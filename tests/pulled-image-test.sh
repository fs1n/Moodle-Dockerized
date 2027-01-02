#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

REGISTRY_NAME="moodle-ult13-registry-$$"
REGISTRY_PORT="${MOODLE_REGISTRY_PORT:-5000}"
IMAGE="localhost:${REGISTRY_PORT}/moodle-dockerized:ult13-pulled"

cleanup() {
    status=$?
    docker rm -f "$REGISTRY_NAME" >/dev/null 2>&1 || true
    docker rmi "$IMAGE" >/dev/null 2>&1 || true
    exit "$status"
}
trap cleanup EXIT

echo "==> Starting a local registry on port $REGISTRY_PORT"
docker run -d --name "$REGISTRY_NAME" -p "${REGISTRY_PORT}:5000" registry:2.8.3 >/dev/null
for _ in $(seq 1 30); do
    curl -fsS "http://localhost:${REGISTRY_PORT}/v2/" >/dev/null 2>&1 && break
    sleep 1
done

echo "==> Building and pushing $IMAGE"
docker build -t "$IMAGE" .
docker push "$IMAGE"
docker rmi "$IMAGE" >/dev/null
if docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "FAIL: the image is still present locally" >&2
    exit 1
fi
echo "Image removed locally; the install test must pull it from the registry"

echo "==> Running the install test against the pulled image"
MOODLE_TEST_IMAGE="$IMAGE" ./tests/install-test.sh
