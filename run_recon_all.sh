#!/bin/bash
# FreeSurfer recon-all wrapper: cortical reconstruction + aparc+aseg parcellation.
#
# Runtime: 6-12 hours per subject. Run on a cluster if possible.
# Idempotent:
#   - If $SUBJECTS_DIR/<sub>/mri/aparc+aseg.mgz exists: exits 0 (no-op).
#   - If subject dir exists but aparc+aseg is missing: resumes recon-all -all.
#   - Otherwise: starts fresh from the T1.
#
# Usage:
#   ./run_recon_all.sh [--openmp N] [--3T] <subject_id> <t1_nifti>

set -euo pipefail

usage() {
    sed -n '2,13p' "$0" >&2
    exit 2
}

openmp_args=()
t3_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --openmp)    openmp_args=(-openmp "$2"); shift 2 ;;
        --3T)        t3_args=(-3T); shift ;;
        -h|--help)   usage ;;
        --)          shift; break ;;
        -*)          echo "Unknown option: $1" >&2; usage ;;
        *)           break ;;
    esac
done

[[ $# -eq 2 ]] || usage
sub="$1"
t1="$2"

: "${SUBJECTS_DIR:?SUBJECTS_DIR is not set - source FreeSurfer first}"
: "${FREESURFER_HOME:?FREESURFER_HOME is not set - source FreeSurfer first}"

for cmd in recon-all mri_info; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required command: $cmd" >&2; exit 3; }
done

aparc="$SUBJECTS_DIR/$sub/mri/aparc+aseg.mgz"

if [[ -f "$aparc" ]]; then
    echo "recon-all already complete for $sub - skipping."
    exit 0
fi

[[ -f "$t1" ]] || { echo "T1 not found: $t1" >&2; exit 4; }
case "$t1" in
    *.nii|*.nii.gz|*.mgz) ;;
    *) echo "T1 must be .nii, .nii.gz, or .mgz: $t1" >&2; exit 4 ;;
esac

t1_nframes="$(mri_info --nframes "$t1" 2>/dev/null | tail -n1 | tr -d '[:space:]')"
[[ "$t1_nframes" == "1" ]] || { echo "T1 must be 3D (got nframes=$t1_nframes)" >&2; exit 4; }

ts_start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "[$ts_start] recon-all start: sub=$sub t1=$t1"

if [[ -d "$SUBJECTS_DIR/$sub" ]]; then
    echo "Subject dir exists - resuming recon-all -all."
    recon-all -s "$sub" -all "${t3_args[@]}" "${openmp_args[@]}"
else
    recon-all -s "$sub" -i "$t1" -all "${t3_args[@]}" "${openmp_args[@]}"
fi

[[ -f "$aparc" ]] || { echo "recon-all finished but $aparc still missing" >&2; exit 5; }

ts_end="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "[$ts_end] recon-all complete: $aparc"
