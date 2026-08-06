#!/bin/bash
# FastSurfer wrapper: fast cortical reconstruction + aparc+aseg parcellation.
#
# Produces a FreeSurfer-compatible subject directory under $SUBJECTS_DIR.
# Runtime: ~1–2 hours (GPU) vs 6–12 hours for recon-all.
#
# Idempotent: skips if mri/aparc+aseg.mgz already exists.
#
# Usage:
#   ./run_fastsurfer.sh [--device cpu|cuda|cuda:N] [--threads N] [--3T] <subject_id> <t1_nifti>
#
# Requires: apptainer/singularity, FreeSurfer license, run_fastsurfer.sh wrapper
#           (pet-ai setup-fastsurfer <license>).

set -euo pipefail

usage() {
    sed -n '2,14p' "$0" >&2
    exit 2
}

device="${PET_AI_FASTSURFER_DEVICE:-auto}"
thread_args=()
t3_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --device)    device="$2"; shift 2 ;;
        --threads)   thread_args=(--threads "$2"); shift 2 ;;
        --3T)        t3_args=(--3T); shift ;;
        -h|--help)   usage ;;
        --)          shift; break ;;
        -*)          echo "Unknown option: $1" >&2; usage ;;
        *)           break ;;
    esac
done

[[ $# -eq 2 ]] || usage
sub="$1"
t1="$2"

: "${SUBJECTS_DIR:?SUBJECTS_DIR is not set}"
: "${FS_LICENSE:?FS_LICENSE is not set - run pet-ai setup-fastsurfer or source freesurfer/env.sh}"

script_dir="$(cd "$(dirname "$0")" && pwd)"
runner="$script_dir/fastsurfer/run_in_container.sh"
if [[ ! -x "$runner" ]]; then
    if [[ -x "$script_dir/fastsurfer_setup.sh" ]]; then
        echo "FastSurfer wrapper missing - run: pet-ai setup-fastsurfer \$FS_LICENSE" >&2
    fi
    exit 3
fi

for cmd in mri_info; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required command: $cmd (source FreeSurfer)" >&2; exit 3; }
done

aparc="$SUBJECTS_DIR/$sub/mri/aparc+aseg.mgz"
orig="$SUBJECTS_DIR/$sub/mri/orig.mgz"

if [[ -f "$aparc" && -f "$orig" ]]; then
    echo "FastSurfer outputs already present for $sub - skipping."
    exit 0
fi

[[ -f "$t1" ]] || { echo "T1 not found: $t1" >&2; exit 4; }
case "$t1" in
    *.nii|*.nii.gz|*.mgz) ;;
    *) echo "T1 must be .nii, .nii.gz, or .mgz: $t1" >&2; exit 4 ;;
esac

t1_abs="$(readlink -f "$t1")"
[[ -f "$t1_abs" ]] || { echo "Could not resolve T1 path: $t1" >&2; exit 4; }

t1_nframes="$(mri_info --nframes "$t1_abs" 2>/dev/null | tail -n1 | tr -d '[:space:]')"
[[ "$t1_nframes" == "1" ]] || { echo "T1 must be 3D (got nframes=$t1_nframes)" >&2; exit 4; }

sd_abs="$(readlink -f "$SUBJECTS_DIR")"
mkdir -p "$sd_abs"

ts_start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "[$ts_start] FastSurfer start: sub=$sub t1=$t1_abs device=$device"

export PET_AI_FASTSURFER_DEVICE="$device"
"$runner" \
    --sid "$sub" \
    --sd "$sd_abs" \
    --t1 "$t1_abs" \
    --device "$device" \
    "${thread_args[@]}" \
    "${t3_args[@]}"

[[ -f "$aparc" ]] || { echo "FastSurfer finished but $aparc still missing" >&2; exit 5; }
[[ -f "$orig"  ]] || { echo "FastSurfer finished but $orig still missing" >&2; exit 5; }

ts_end="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "[$ts_end] FastSurfer complete: $aparc"
