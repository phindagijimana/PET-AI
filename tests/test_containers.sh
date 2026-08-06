#!/bin/bash
# Smoke-test all PET-AI Apptainer layers (FreeSurfer, FastSurfer, compute).
#
# Usage:
#   ./tests/test_containers.sh              # quick smoke (no GPU FastSurfer run)
#   ./tests/test_containers.sh --e2e        # also rerun AI pipeline on sub-URMC07
#   ./tests/test_containers.sh --fastsurfer # submit GPU SLURM FastSurfer job
#
# Full FastSurfer reconstruction (~1–2 hr) requires a GPU node; use --fastsurfer
# or: sbatch slurm/test_fastsurfer.sh

set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-smoke}"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

cd "$repo_dir"

echo "=== PET-AI container smoke test ==="
echo "Repo: $repo_dir"
echo

# ---- Compute container -------------------------------------------------------
[[ -x "$repo_dir/compute/run_in_container.sh" ]] \
    || fail "compute wrapper missing - run: pet-ai setup-compute"
[[ -f "$repo_dir/compute/pet_ai_compute.sif" ]] \
    || fail "compute SIF missing - run: pet-ai setup-compute"

"$repo_dir/run_compute_py.sh" "$repo_dir/compute_ai.py" --help >/dev/null \
    || fail "compute container exec"
"$repo_dir/compute/run_in_container.sh" "$repo_dir/compute_ai.py" --help >/dev/null \
    || fail "compute run_in_container.sh"

if command -v apptainer >/dev/null; then
    apptainer exec "$repo_dir/compute/pet_ai_compute.sif" python3 -c \
        "import reportlab, matplotlib, pandas, numpy" \
        || fail "compute container imports"
fi
pass "compute container (pet_ai_compute.sif)"

# ---- FreeSurfer container ----------------------------------------------------
[[ -f "$repo_dir/freesurfer/env.sh" ]] \
    || fail "freesurfer env missing - run: pet-ai setup <license>"
# shellcheck disable=SC1091
source "$repo_dir/freesurfer/env.sh"

t1="$repo_dir/Data_PET/sub-URMC07/anat/sub-URMC07_T1w.nii.gz"
[[ -f "$t1" ]] || fail "test T1 missing: $t1"
mri_info --nframes "$t1" >/dev/null || fail "FreeSurfer mri_info via container"
pass "FreeSurfer container (freesurfer_7.4.1.sif shims)"

# ---- FastSurfer container ----------------------------------------------------
[[ -x "$repo_dir/fastsurfer/run_in_container.sh" ]] \
    || fail "FastSurfer wrapper missing - run: pet-ai setup-fastsurfer <license>"
# shellcheck disable=SC1091
source "$repo_dir/fastsurfer/env.sh"
[[ -f "${PET_AI_FASTSURFER_SIF:-}" ]] || fail "FastSurfer SIF not configured"

apptainer="${APPTAINER:-$(command -v apptainer || command -v singularity)}"
"$apptainer" exec --cleanenv \
    --bind "$FS_LICENSE:/fs_license.txt:ro" \
    --bind /mnt/nfs --bind /tmp \
    "$PET_AI_FASTSURFER_SIF" \
    run_fastsurfer.sh --help >/dev/null \
    || fail "FastSurfer container help"
pass "FastSurfer container ($PET_AI_FASTSURFER_SIF)"

# Skip path (does not exec reconstruction)
"$repo_dir/run_fastsurfer.sh" sub-URMC07 "$t1" >/dev/null \
    || fail "run_fastsurfer.sh skip path"
pass "run_fastsurfer.sh idempotent skip"

# ---- Synthetic compute tests (via container when available) ------------------
"$repo_dir/pet-ai" test || fail "pet-ai test"
pass "compute_ai + aggregate (pet-ai test)"

if [[ "$mode" == --e2e || "$mode" == --full ]]; then
    echo
    echo "=== End-to-end pipeline (FreeSurfer + compute, existing recon-all) ==="
    pet="$repo_dir/Data_PET/sub-URMC07/pet/sub-URMC07_trc-18FFDG_rec-acstat_pet.nii.gz"
    [[ -f "$pet" ]] || fail "test PET missing: $pet"
    "$repo_dir/pet-ai" run --overwrite --report sub-URMC07 "$pet"
    [[ -f "$repo_dir/outputs/sub-URMC07/stats/pet-ai.csv" ]] \
        || fail "missing pet-ai.csv"
    [[ -f "$repo_dir/outputs/sub-URMC07/reports/report.pdf" ]] \
        || fail "missing report.pdf"
    pass "full pipeline on sub-URMC07 (~3 min)"
fi

if [[ "$mode" == --fastsurfer ]]; then
    echo
    echo "=== Submitting GPU FastSurfer SLURM test (sub-TEST-FS) ==="
    job_id="$(sbatch --parsable "$repo_dir/slurm/test_fastsurfer.sh")"
    echo "Submitted SLURM job $job_id"
    echo "Monitor:  squeue -j $job_id"
    echo "Log:      slurm/logs/test_fastsurfer_${job_id}.log"
fi

echo
echo "All requested container checks passed."
