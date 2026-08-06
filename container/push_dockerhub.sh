#!/bin/bash
# Build and push the PET-AI compute image to Docker Hub.
#
# Usage:
#   ./container/push_dockerhub.sh [tag]
#
# Requires: podman or docker, and a Docker Hub login:
#   podman login docker.io
#
# Default image: docker.io/phindagijimana/pet-ai-compute:<tag>
# Override with PET_AI_DOCKER_IMAGE (full name without tag).

set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:-latest}"
image_base="${PET_AI_DOCKER_IMAGE:-docker.io/phindagijimana/pet-ai-compute}"
image="${image_base}:${tag}"

if command -v podman >/dev/null; then
    BUILDER=(podman)
    export CONTAINERS_STORAGE_DRIVER=vfs
    export TMPDIR="${TMPDIR:-/tmp}"
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg-runtime-${USER:-nobody}}"
    mkdir -p "$XDG_RUNTIME_DIR" "$TMPDIR"
    PODMAN_ROOT="${PODMAN_ROOT:-/tmp/podman-root-${USER:-nobody}}"
    mkdir -p "$PODMAN_ROOT"
    BUILDER=(podman --root "$PODMAN_ROOT")
elif command -v docker >/dev/null; then
    BUILDER=(docker)
else
    echo "Need podman or docker on PATH" >&2
    exit 3
fi

echo "Building $image from $repo_dir/container/Dockerfile ..."
"${BUILDER[@]}" build \
    -f "$repo_dir/container/Dockerfile" \
    -t "$image" \
    "$repo_dir"

if [[ "$tag" != "latest" ]]; then
    latest="${image_base}:latest"
    echo "Tagging $latest"
    "${BUILDER[@]}" tag "$image" "$latest"
fi

echo "Pushing $image ..."
"${BUILDER[@]}" push "$image"

if [[ "$tag" != "latest" ]]; then
    echo "Pushing ${image_base}:latest ..."
    "${BUILDER[@]}" push "${image_base}:latest"
fi

echo
echo "Published: $image"
echo "Apptainer pull example:"
echo "  apptainer pull docker://phindagijimana/pet-ai-compute:${tag}"
