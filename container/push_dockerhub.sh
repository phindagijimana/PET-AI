#!/bin/bash
# Build and push the PET-AI compute image to Docker Hub.
#
# Usage:
#   export DOCKERHUB_USER=phindagijimana
#   export DOCKERHUB_TOKEN=dckr_pat_xxxxxxxx   # real token, not a placeholder
#   ./container/push_dockerhub.sh [tag]
#
# On URMC OOD/compute nodes, podman/docker build fails (no subuid). This script
# builds an Apptainer SIF locally, then pushes it to Docker Hub with:
#   apptainer push ... docker://phindagijimana/pet-ai-compute:<tag>
#
# Alternative: push git to GitHub and run Actions workflow
#   .github/workflows/docker-publish.yml
#
# Default image: docker.io/phindagijimana/pet-ai-compute:<tag>

set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:-latest}"
image_base="${PET_AI_DOCKER_IMAGE:-docker.io/phindagijimana/pet-ai-compute}"
image="${image_base}:${tag}"
user="${DOCKERHUB_USER:-phindagijimana}"
sif="${PET_AI_COMPUTE_SIF:-$repo_dir/compute/pet_ai_compute.sif}"

build_tmp="$repo_dir/compute/build-tmp"
mkdir -p "$build_tmp" "$repo_dir/compute/cache"
export APPTAINER_TMPDIR="$build_tmp"
export APPTAINER_CACHEDIR="$repo_dir/compute/cache"
export PROOT_TMP_DIR="$build_tmp"
export TMPDIR="$build_tmp"

apptainer_cmd() {
    command -v apptainer >/dev/null || command -v singularity >/dev/null || {
        echo "Apptainer/Singularity required on this host" >&2
        exit 3
    }
    command -v apptainer || command -v singularity
}

require_dockerhub_auth() {
    if [[ -z "${DOCKERHUB_TOKEN:-}" ]]; then
        cat >&2 <<EOF
Docker Hub token required:

  export DOCKERHUB_USER=$user
  export DOCKERHUB_TOKEN=dckr_pat_xxxxxxxx

Create a token at: https://hub.docker.com/settings/security
EOF
        exit 4
    fi
    if [[ "$DOCKERHUB_TOKEN" == *"your Docker Hub"* ]] || [[ "$DOCKERHUB_TOKEN" == "<"* ]]; then
        echo "DOCKERHUB_TOKEN looks like a placeholder — paste your real token." >&2
        exit 4
    fi
}

write_docker_authfile() {
    local authfile="$build_tmp/docker-auth.json"
    local auth
    auth="$(printf '%s:%s' "$user" "$DOCKERHUB_TOKEN" | base64 | tr -d '\n')"
    cat > "$authfile" <<EOF
{
  "auths": {
    "https://index.docker.io/v1/": {
      "auth": "$auth"
    }
  }
}
EOF
    echo "$authfile"
}

ensure_sif() {
    local apptainer def
    apptainer="$(apptainer_cmd)"
    def="$repo_dir/container/pet_ai_compute.def"
    [[ -f "$def" ]] || { echo "Missing Apptainer def: $def" >&2; exit 4; }

    if [[ -f "$sif" ]]; then
        echo "Using existing SIF: $sif"
        return 0
    fi

    echo "Building SIF (first time; ~2–5 min)..."
    echo "  def: $def"
    echo "  out: $sif"
    "$apptainer" build --force "$sif" "$def"
}

push_sif_to_dockerhub() {
    require_dockerhub_auth
    local apptainer authfile uri
    apptainer="$(apptainer_cmd)"
    authfile="$(write_docker_authfile)"
    uri="docker://${image_base#docker.io/}:${tag}"

    echo "Pushing SIF to Docker Hub via Apptainer..."
    echo "  sif:  $sif"
    echo "  uri:  $uri"

    "$apptainer" push --allow-unsigned --authfile "$authfile" "$sif" "$uri"

    if [[ "$tag" != "latest" ]]; then
        uri_latest="docker://${image_base#docker.io/}:latest"
        echo "Tagging latest: $uri_latest"
        "$apptainer" push --allow-unsigned --authfile "$authfile" "$sif" "$uri_latest"
    fi
}

push_with_podman_or_docker() {
    local builder=()
    if command -v docker >/dev/null; then
        builder=(docker)
    elif command -v podman >/dev/null; then
        export CONTAINERS_STORAGE_DRIVER=vfs
        export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg-runtime-${USER:-nobody}}"
        mkdir -p "$XDG_RUNTIME_DIR"
        local podman_root="${PODMAN_ROOT:-/tmp/podman-root-${USER:-nobody}}"
        mkdir -p "$podman_root"
        builder=(podman --root "$podman_root")
    else
        return 1
    fi

    echo "Building $image with ${builder[*]} ..."
    if ! "${builder[@]}" build \
        -f "$repo_dir/container/Dockerfile" \
        -t "$image" \
        -t "${image_base}:latest" \
        "$repo_dir"; then
        return 1
    fi

    require_dockerhub_auth
    echo "$DOCKERHUB_TOKEN" | "${builder[@]}" login docker.io -u "$user" --password-stdin
    "${builder[@]}" push "$image"
    "${builder[@]}" push "${image_base}:latest"
}

main() {
    echo "Repo: $repo_dir"
    echo "Target: $image (+ ${image_base}:latest)"
    echo

    if [[ "${PET_AI_USE_DOCKER_BUILD:-}" == 1 ]]; then
        push_with_podman_or_docker
    elif push_with_podman_or_docker 2>/dev/null; then
        :
    else
        echo "podman/docker build unavailable on this host — using Apptainer SIF push." >&2
        ensure_sif
        push_sif_to_dockerhub
    fi

    echo
    echo "Published: $image"
    echo "Apptainer pull example:"
    echo "  apptainer pull docker://phindagijimana/pet-ai-compute:${tag}"
}

main "$@"
