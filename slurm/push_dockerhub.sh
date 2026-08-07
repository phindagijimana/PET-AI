#!/bin/bash
#SBATCH --job-name=petai-docker-push
#SBATCH --partition=general
#SBATCH --cpus-per-task=4
#SBATCH --mem=8G
#SBATCH --time=01:00:00
#SBATCH --output=/mnt/nfs/home/urmc-sh.rochester.edu/pndagiji/Documents/PET-AI/slurm/logs/docker_push_%j.log

# Build PET-AI compute Docker image and push to Docker Hub.
# Requires Docker Hub credentials on the build node:
#   export DOCKERHUB_USER=phindagijimana321
#   export DOCKERHUB_TOKEN=...
# or: podman login docker.io  (before sbatch, credentials in ~/.config/containers/auth.json)

set -euo pipefail

REPO="/mnt/nfs/home/urmc-sh.rochester.edu/pndagiji/Documents/PET-AI"
TAG="${PET_AI_DOCKER_TAG:-1.0.0}"
IMAGE="docker.io/${DOCKERHUB_USER:-phindagijimana321}/pet-ai-compute"

echo "Host: $(hostname)"
echo "Image: ${IMAGE}:${TAG}"

cd "$REPO"

if command -v docker >/dev/null; then
    BUILDER=(docker)
elif command -v podman >/dev/null; then
    export CONTAINERS_STORAGE_DRIVER="${CONTAINERS_STORAGE_DRIVER:-vfs}"
    export TMPDIR="${TMPDIR:-/tmp}"
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg-runtime-${USER:-nobody}}"
    mkdir -p "$XDG_RUNTIME_DIR" "$TMPDIR"
    PODMAN_ROOT="${PODMAN_ROOT:-/tmp/podman-root-${USER:-nobody}}"
    mkdir -p "$PODMAN_ROOT"
    BUILDER=(podman --root "$PODMAN_ROOT")
else
    echo "No docker or podman on PATH" >&2
    exit 3
fi

echo "Builder: ${BUILDER[*]}"

"${BUILDER[@]}" build \
    -f "$REPO/container/Dockerfile" \
    -t "${IMAGE}:${TAG}" \
    -t "${IMAGE}:latest" \
    "$REPO"

if [[ -n "${DOCKERHUB_TOKEN:-}" ]]; then
    echo "$DOCKERHUB_TOKEN" | "${BUILDER[@]}" login docker.io -u "${DOCKERHUB_USER:-phindagijimana321}" --password-stdin
fi

"${BUILDER[@]}" push "${IMAGE}:${TAG}"
"${BUILDER[@]}" push "${IMAGE}:latest"

echo "Published ${IMAGE}:${TAG} and ${IMAGE}:latest"
