# PET-AI compute container

## Source of truth

**`container/Dockerfile`** is the canonical image definition.

| Environment | How you get the image |
|-------------|------------------------|
| **Docker Hub** (publish) | GitHub Actions → `phindagijimana321/pet-ai-compute` |
| **URMC cluster** (run) | `apptainer pull docker://phindagijimana321/pet-ai-compute:latest` |
| **Offline / no Hub** | `apptainer build compute/pet_ai_compute.sif container/pet_ai_compute.def` |

## Why not push SIF → Docker from OOD?

On URMC login nodes, converting Apptainer SIF to Docker (`skopeo copy sif:… docker:…`)
fails because `/var/tmp` is not usable for `fakeroot`. This is a cluster policy limit,
not a bug in PET-AI.

**Docker → SIF works fine** (`apptainer pull docker://…`), so the supported flow is:

```
Dockerfile  →  GitHub Actions  →  Docker Hub  →  apptainer pull  →  local .sif
```

Do **not** rely on pushing a locally built SIF to Docker Hub from OOD.

## Publish to Docker Hub

1. Push this repo to GitHub.
2. Set repository secrets: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`.
3. Run **Actions → “Publish compute image”** (or tag `v*`).

Or from a laptop with Docker:

```bash
docker login -u phindagijimana321
./container/push_dockerhub.sh 1.0.0
```

## Install on the cluster

```bash
pet-ai setup-compute          # pulls from Docker Hub if no local SIF
pet-ai setup-compute --pull   # refresh SIF from Docker Hub
source ./compute/env.sh
```

Manual pull:

```bash
apptainer pull compute/pet_ai_compute.sif \
  docker://phindagijimana321/pet-ai-compute:1.0.0
```

## Files

| File | Purpose |
|------|---------|
| `Dockerfile` | Canonical image (Python 3.11 + reportlab/matplotlib/pandas) |
| `pet_ai_compute.def` | Offline Apptainer build only (same content as Dockerfile) |
| `push_dockerhub.sh` | Publish helper (Docker build or GitHub Actions instructions) |
