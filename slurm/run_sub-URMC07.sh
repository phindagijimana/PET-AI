#!/bin/bash
# SLURM interactive runner: recon-all + PET-AI for sub-URMC07 (Data_PET).
set -euo pipefail

REPO="/mnt/nfs/home/urmc-sh.rochester.edu/pndagiji/Documents/PET-AI"
SUB="sub-URMC07"
T1="$REPO/Data_PET/$SUB/anat/${SUB}_T1w.nii.gz"
PET="$REPO/Data_PET/$SUB/pet/${SUB}_trc-18FFDG_rec-acstat_pet.nii.gz"
LOG_DIR="$REPO/slurm/logs"
mkdir -p "$LOG_DIR"

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
LOG="$LOG_DIR/${SUB}_${ts}.log"

exec > >(tee -a "$LOG") 2>&1

echo "=============================================="
echo "PET-AI SLURM run: $SUB"
echo "Started:  $(date)"
echo "Host:     $(hostname)"
echo "SLURM:    job=${SLURM_JOB_ID:-local} partition=${SLURM_JOB_PARTITION:-n/a} cpus=${SLURM_CPUS_ON_NODE:-n/a}"
echo "T1:       $T1"
echo "PET:      $PET"
echo "Log:      $LOG"
echo "=============================================="

[[ -f "$T1"  ]] || { echo "Missing T1:  $T1" >&2; exit 4; }
[[ -f "$PET" ]] || { echo "Missing PET: $PET" >&2; exit 4; }

cd "$REPO"
source "$REPO/freesurfer/env.sh"
export OMP_NUM_THREADS="${SLURM_CPUS_ON_NODE:-4}"

# recon-all (if needed) + bbregister + AI — ~6–12 hr for recon-all, then ~5 min AI
"$REPO/pet-ai" run --overwrite --t1 "$T1" "$SUB" "$PET"

echo "=============================================="
echo "Finished: $(date)"
echo "AI CSV:   $SUBJECTS_DIR/$SUB/stats/pet-ai.csv"
echo "=============================================="
