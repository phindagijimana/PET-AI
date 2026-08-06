#!/bin/bash
#SBATCH --job-name=petai-fastsurfer-test
#SBATCH --partition=general
#SBATCH --gres=gpu:l40s.24g:1
#SBATCH --cpus-per-task=8
#SBATCH --mem=32G
#SBATCH --time=04:00:00
#SBATCH --output=/mnt/nfs/home/urmc-sh.rochester.edu/pndagiji/Documents/PET-AI/slurm/logs/test_fastsurfer_%j.log

# End-to-end FastSurfer container test on a throwaway subject ID.
# Uses sub-URMC07 T1/PET; does not modify sub-URMC07 recon-all outputs.

set -euo pipefail

REPO="/mnt/nfs/home/urmc-sh.rochester.edu/pndagiji/Documents/PET-AI"
SUB="sub-TEST-FS"
SRC="sub-URMC07"
T1="$REPO/Data_PET/$SRC/anat/${SRC}_T1w.nii.gz"
PET="$REPO/Data_PET/$SRC/pet/${SRC}_trc-18FFDG_rec-acstat_pet.nii.gz"
LOG_DIR="$REPO/slurm/logs"

mkdir -p "$LOG_DIR"

echo "=============================================="
echo "PET-AI FastSurfer container test"
echo "Started:  $(date)"
echo "Host:     $(hostname)"
echo "SLURM:    job=${SLURM_JOB_ID:-local} partition=${SLURM_JOB_PARTITION:-n/a}"
echo "Subject:  $SUB (T1/PET from $SRC)"
echo "T1:       $T1"
echo "PET:      $PET"
echo "=============================================="

command -v nvidia-smi >/dev/null && nvidia-smi -L || echo "WARNING: nvidia-smi not found"

cd "$REPO"
source "$REPO/freesurfer/env.sh"
source "$REPO/fastsurfer/env.sh"
source "$REPO/compute/env.sh"

export PET_AI_FASTSURFER_DEVICE=cuda
export OMP_NUM_THREADS="${SLURM_CPUS_ON_NODE:-8}"

# Remove prior test subject if present
if [[ -d "$SUBJECTS_DIR/$SUB" ]]; then
    echo "Removing prior test subject dir: $SUBJECTS_DIR/$SUB"
    rm -rf "$SUBJECTS_DIR/$SUB"
fi

echo
echo "--- Step 1: FastSurfer via container ---"
time "$REPO/pet-ai" recon-all --fastsurfer --device cuda --threads 4 "$SUB" "$T1"

aparc="$SUBJECTS_DIR/$SUB/mri/aparc+aseg.mgz"
orig="$SUBJECTS_DIR/$SUB/mri/orig.mgz"
[[ -f "$aparc" ]] || { echo "FAIL: missing $aparc" >&2; exit 5; }
[[ -f "$orig"  ]] || { echo "FAIL: missing $orig" >&2; exit 5; }
echo "OK: FastSurfer outputs present"

echo
echo "--- Step 2: PET-AI pipeline (bbregister + AI + report) ---"
time "$REPO/pet-ai" run --overwrite --report "$SUB" "$PET"

out_csv="$REPO/outputs/$SUB/stats/pet-ai.csv"
prov="$REPO/outputs/$SUB/stats/pet-ai.provenance.json"
report="$REPO/outputs/$SUB/reports/report.pdf"

[[ -f "$out_csv" ]] || { echo "FAIL: missing $out_csv" >&2; exit 5; }
[[ -f "$prov"   ]] || { echo "FAIL: missing $prov" >&2; exit 5; }
[[ -f "$report" ]] || { echo "FAIL: missing $report" >&2; exit 5; }

grep -q '"structural_method": "fastsurfer"' "$prov" \
    || { echo "FAIL: provenance structural_method != fastsurfer" >&2; cat "$prov"; exit 5; }

echo "=============================================="
echo "PASS: FastSurfer container + full pipeline"
echo "Finished: $(date)"
echo "AI CSV:   $out_csv"
echo "Report:   $report"
echo "bbregister cost: $(grep bbregister_mincost "$prov" | head -1)"
echo "=============================================="
