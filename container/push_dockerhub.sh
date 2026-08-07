#!/bin/bash
# Build and push the PET-AI compute image to Docker Hub.
#
# Usage:
#   podman login docker.io -u phindagijimana321
#   ./container/push_dockerhub.sh [tag]
#
# Or:
#   export DOCKERHUB_USER=phindagijimana321
#   export DOCKERHUB_TOKEN=dckr_pat_xxxxxxxx
#   ./container/push_dockerhub.sh [tag]
#
# On URMC OOD: podman login stores credentials in
#   /run/user/<uid>/containers/auth.json
# (not ~/.config/containers/auth.json).
#
# If skopeo sif push fails with /var/tmp "Permission denied", use GitHub Actions:
#   .github/workflows/docker-publish.yml
#   Secrets: DOCKERHUB_USERNAME=phindagijimana321, DOCKERHUB_TOKEN=<token>

set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:-latest}"
image_base="${PET_AI_DOCKER_IMAGE:-docker.io/phindagijimana321/pet-ai-compute}"
image="${image_base}:${tag}"
user="${DOCKERHUB_USER:-phindagijimana321}"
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

write_docker_authfile() {
    local authfile="$build_tmp/docker-auth.json"
    local auth
    auth="$(printf '%s:%s' "$user" "$DOCKERHUB_TOKEN" | base64 | tr -d '\n')"
    cat > "$authfile" <<EOF
{
  "auths": {
    "https://index.docker.io/v1/": {
      "auth": "$auth"
    },
    "docker.io": {
      "auth": "$auth"
    }
  }
}
EOF
    echo "$authfile"
}

normalize_authfile() {
    local src="$1" dst="$2"
    python3 - <<PY
import json
with open("$src") as f:
    d = json.load(f)
auths = d.setdefault("auths", {})
if "docker.io" in auths:
    auths.setdefault("https://index.docker.io/v1/", auths["docker.io"])
with open("$dst", "w") as f:
    json.dump(d, f)
PY
}

resolve_authfile() {
    if [[ -n "${DOCKERHUB_TOKEN:-}" ]]; then
        if [[ "$DOCKERHUB_TOKEN" == *"your Docker Hub"* ]] || [[ "$DOCKERHUB_TOKEN" == "<"* ]]; then
            echo "DOCKERHUB_TOKEN looks like a placeholder — paste your real token." >&2
            exit 4
        fi
        write_docker_authfile
        return 0
    fi

    local candidates=(
        "${DOCKER_AUTHFILE:-}"
        "${XDG_RUNTIME_DIR:-}/containers/auth.json"
        "/run/user/$(id -u)/containers/auth.json"
        "${HOME}/.config/containers/auth.json"
        "${XDG_CONFIG_HOME:-}/containers/auth.json"
    )
    local c normalized="$build_tmp/docker-auth-normalized.json"
    for c in "${candidates[@]}"; do
        if [[ -n "$c" && -f "$c" ]]; then
            normalize_authfile "$c" "$normalized"
            echo "Using credentials from: $c" >&2
            echo "$normalized"
            return 0
        fi
    done

    cat >&2 <<EOF
Docker Hub credentials not found.

Log in on this node (password = access token, not account password):

  podman login docker.io -u $user

or:

  export DOCKERHUB_USER=$user
  export DOCKERHUB_TOKEN=dckr_pat_xxxxxxxx

Create a token at: https://hub.docker.com/settings/security
EOF
    exit 4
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
    "$apptainer" build --force "$sif" "$def"
}

push_sif_to_dockerhub() {
    command -v skopeo >/dev/null || {
        echo "skopeo is required to push SIF images to Docker Hub" >&2
        exit 3
    }
    local authfile uri uri_latest
    authfile="$(resolve_authfile)"
    uri="docker://${image_base#docker.io/}:${tag}"

    echo "Pushing SIF to Docker Hub via skopeo..."
    echo "  sif:  $sif"
    echo "  uri:  $uri"

    if ! skopeo copy --authfile "$authfile" "sif:$sif" "$uri"; then
        cat >&2 <<EOF

Push failed on this node (common on URMC OOD: /var/tmp is not usable for SIF conversion).

Use GitHub Actions instead:
  1. git push origin main
  2. GitHub repo → Settings → Secrets → Actions:
       DOCKERHUB_USERNAME = phindagijimana321
       DOCKERHUB_TOKEN    = <your token>
  3. Actions → "Publish compute image" → Run workflow

Or build/push from a machine with Docker Desktop:
  docker login -u phindagijimana321
  ./container/push_dockerhub.sh $tag
EOF
        exit 5
    fi

    if [[ "$tag" != "latest" ]]; then
        uri_latest="docker://${image_base#docker.io/}:latest"
        echo "Tagging latest: $uri_latest"
        skopeo copy --authfile "$authfile" "sif:$sif" "$uri_latest"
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

    local authfile
    authfile="$(resolve_authfile)"
    if [[ -n "${DOCKERHUB_TOKEN:-}" ]]; then
        echo "$DOCKERHUB_TOKEN" | "${builder[@]}" login docker.io -u "$user" --password-stdin
    fi

    "${builder[@]}" push --authfile "$authfile" "$image"
    "${builder[@]}" push --authfile "$authfile" "${image_base}:latest"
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
        echo "podman/docker build unavailable — using Apptainer SIF + skopeo push." >&2
        ensure_sif
        push_sif_to_dockerhub
    fi

    echo
    echo "Published: $image"
    echo "Apptainer pull example:"
    echo "  apptainer pull docker://phindagijimana321/pet-ai-compute:${tag}"
}

main "$@"
