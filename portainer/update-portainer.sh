#!/usr/bin/env bash
set -euo pipefail

# Pull first, then replace the container so a failed pull leaves the running
# Portainer untouched. The previous image is restored if the new container
# fails to start.

CONTAINER_NAME="${PORTAINER_CONTAINER_NAME:-portainer}"
DATA_VOLUME="${PORTAINER_DATA_VOLUME:-portainer_data}"
IMAGE_REPO="${PORTAINER_IMAGE_REPO:-portainer/portainer-ce}"
VERSION_TAG="${1:-latest}"
HTTP_PORT="${PORTAINER_HTTP_PORT:-9000}"
HTTPS_PORT="${PORTAINER_HTTPS_PORT:-9443}"
LOG_LEVEL="${PORTAINER_LOG_LEVEL:-DEBUG}"

if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [version-tag]" >&2
    exit 2
fi

if [[ -z "$VERSION_TAG" ]]; then
    echo "Version tag must not be empty." >&2
    exit 2
fi

if ! command -v docker >/dev/null 2>&1; then
    echo "docker is required but was not found in PATH." >&2
    exit 1
fi

IMAGE_REF="${IMAGE_REPO}:${VERSION_TAG}"

run_portainer() {
    local image_ref="$1"
    docker run -d \
        --name "$CONTAINER_NAME" \
        --restart=always \
        -p "${HTTP_PORT}:9000" \
        -p "${HTTPS_PORT}:9443" \
        -v /var/run/docker.sock:/var/run/docker.sock \
        -v "${DATA_VOLUME}:/data" \
        "$image_ref" \
        --log-level="$LOG_LEVEL" >/dev/null
}

old_image_id=""
if docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
    old_image_id="$(docker inspect -f '{{.Image}}' "$CONTAINER_NAME")"
fi

echo "Pulling ${IMAGE_REF}..."
docker pull "$IMAGE_REF"

if [[ -n "$old_image_id" ]]; then
    echo "Replacing container ${CONTAINER_NAME}..."
    docker stop "$CONTAINER_NAME" >/dev/null 2>&1 || true
    docker rm "$CONTAINER_NAME" >/dev/null 2>&1 || true
fi

if ! run_portainer "$IMAGE_REF"; then
    echo "Failed to start ${IMAGE_REF}." >&2
    if [[ -n "$old_image_id" ]]; then
        echo "Attempting rollback to previous Portainer image..." >&2
        docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
        if run_portainer "$old_image_id"; then
            echo "Rolled back to previous Portainer image." >&2
        else
            echo "Rollback failed; check 'docker logs ${CONTAINER_NAME}'." >&2
        fi
    fi
    exit 1
fi

echo "Portainer ${VERSION_TAG} is running (HTTP ${HTTP_PORT}, HTTPS ${HTTPS_PORT})."
