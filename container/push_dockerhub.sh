#!/bin/bash
# Publish the PET-AI compute image to Docker Hub.
#
# Canonical image: container/Dockerfile
#
# URMC OOD cannot convert Apptainer SIF → Docker (skopeo/fakeroot /var/tmp limit).
# Publish from GitHub Actions or a machine with Docker — not by pushing a local SIF.
#
# Usage:
#   ./container/push_dockerhub.sh [tag]              # needs docker or podman build
#   ./container/push_dockerhub.sh --instructions     # show GitHub Actions steps
#
# Cluster install (Docker → SIF, works on OOD):
#   pet-ai setup-compute --pull

set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:-latest}"
user="${DOCKERHUB_USER:-phindagijimana321}"
image_base="${PET_AI_DOCKER_IMAGE:-docker.io/phindagijimana321/pet-ai-compute}"
image="${image_base}:${tag}"

print_github_instructions() {
    cat <<EOF
Publish from GitHub Actions (recommended on URMC):

  1. git push origin main
  2. GitHub repo → Settings → Secrets → Actions:
       DOCKERHUB_USERNAME = phindagijimana321
       DOCKERHUB_TOKEN    = <access token from hub.docker.com/settings/security>
  3. Actions → "Publish compute image" → Run workflow

Image: phindagijimana321/pet-ai-compute:1.0.0 and :latest

After publish, on the cluster:
  pet-ai setup-compute --pull
EOF
}

resolve_authfile() {
    if [[ -n "${DOCKERHUB_TOKEN:-}" ]]; then
        local authfile="$repo_dir/compute/build-tmp/docker-auth.json"
        mkdir -p "$(dirname "$authfile")"
        local auth
        auth="$(printf '%s:%s' "$user" "$DOCKERHUB_TOKEN" | base64 | tr -d '\n')"
        cat > "$authfile" <<EOF
{"auths":{"https://index.docker.io/v1/":{"auth":"$auth"},"docker.io":{"auth":"$auth"}}}
EOF
        echo "$authfile"
        return 0
    fi
    for c in \
        "${DOCKER_AUTHFILE:-}" \
        "${XDG_RUNTIME_DIR:-}/containers/auth.json" \
        "/run/user/$(id -u)/containers/auth.json" \
        "${HOME}/.config/containers/auth.json"; do
        [[ -n "$c" && -f "$c" ]] && { echo "$c"; return 0; }
    done
    echo "Log in first: podman login docker.io -u $user  (or set DOCKERHUB_TOKEN)" >&2
    exit 4
}

push_with_docker() {
    local builder authfile=()
    authfile="$(resolve_authfile)"
    if command -v docker >/dev/null; then
        builder=(docker)
    elif command -v podman >/dev/null; then
        export CONTAINERS_STORAGE_DRIVER=vfs
        export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg-${USER:-nobody}}"
        mkdir -p "$XDG_RUNTIME_DIR"
        local root="${PODMAN_ROOT:-/tmp/podman-root-${USER:-nobody}}"
        mkdir -p "$root"
        builder=(podman --root "$root")
    else
        echo "docker/podman not found on this host." >&2
        print_github_instructions
        exit 3
    fi

    echo "Building from container/Dockerfile → $image"
    if ! "${builder[@]}" build \
        -f "$repo_dir/container/Dockerfile" \
        -t "$image" \
        -t "${image_base}:latest" \
        "$repo_dir"; then
        echo >&2
        echo "Build failed (common on URMC OOD: no subuid for podman)." >&2
        print_github_instructions
        exit 5
    fi

    if [[ -n "${DOCKERHUB_TOKEN:-}" ]]; then
        echo "$DOCKERHUB_TOKEN" | "${builder[@]}" login docker.io -u "$user" --password-stdin
    fi
    "${builder[@]}" push --authfile "$authfile" "$image"
    [[ "$tag" == "latest" ]] || "${builder[@]}" push --authfile "$authfile" "${image_base}:latest"
    echo "Published: $image"
}

main() {
    case "${1:-}" in
        -h|--help|--instructions)
            print_github_instructions
            exit 0
            ;;
    esac
    echo "Repo:  $repo_dir"
    echo "Image: $image"
    echo
    push_with_docker
    echo
    echo "Cluster install:"
    echo "  pet-ai setup-compute --pull"
}

main "$@"
