#!/bin/bash
# Batch wrapper: run pet_asymmetry.sh over a subject list and aggregate results.
#
# Input list format: one subject per line, tab-separated, 2 or 3 columns:
#     <subject_id><TAB><pet_nifti_path>[<TAB><t1_nifti_path>]
# If a T1 path is given and aparc+aseg.mgz is missing for that subject,
# recon-all (or FastSurfer with --fastsurfer) is run automatically.
# Lines starting with '#' are ignored.
#
# Per-subject failures are logged but do not abort the batch.
#
# Usage:
#   ./pet_asymmetry_batch.sh [--overwrite] [--fastsurfer] <sublist.tsv> <group_out_dir>

set -euo pipefail

usage() {
    sed -n '2,16p' "$0" >&2
    exit 2
}

overwrite_flag=""
fastsurfer_flag=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --overwrite)  overwrite_flag="--overwrite"; shift ;;
        --fastsurfer) fastsurfer_flag="--fastsurfer"; shift ;;
        -h|--help)   usage ;;
        *)           break ;;
    esac
done

[[ $# -eq 2 ]] || usage
sublist="$1"
group_dir="$2"

[[ -f "$sublist" ]] || { echo "Sublist not found: $sublist" >&2; exit 4; }
mkdir -p "$group_dir"

script_dir="$(cd "$(dirname "$0")" && pwd)"
log="$group_dir/batch.log"
fail_log="$group_dir/batch.failed.tsv"
: > "$log"
: > "$fail_log"

success_csvs=()

while IFS=$'\t' read -r sub pet t1 || [[ -n "$sub" ]]; do
    [[ -z "$sub" || "$sub" =~ ^# ]] && continue
    echo "[$(date -u +%H:%M:%S)] subject=$sub pet=$pet t1=${t1:-<none>}" | tee -a "$log"

    t1_args=()
    [[ -n "${t1:-}" ]] && t1_args=(--t1 "$t1")

    if "$script_dir/pet_asymmetry.sh" $overwrite_flag $fastsurfer_flag "${t1_args[@]}" "$sub" "$pet" >>"$log" 2>&1; then
        success_csvs+=("$SUBJECTS_DIR/$sub/stats/pet-ai.csv")
        echo "  OK" | tee -a "$log"
    else
        rc=$?
        printf '%s\t%s\t%s\trc=%d\n' "$sub" "$pet" "${t1:-}" "$rc" >> "$fail_log"
        echo "  FAILED (rc=$rc) - see $log" >&2
    fi
done < "$sublist"

if [[ ${#success_csvs[@]} -eq 0 ]]; then
    echo "No subjects completed successfully." >&2
    exit 6
fi

"$script_dir/run_compute_py.sh" "$script_dir/aggregate_ai.py" \
    --inputs "${success_csvs[@]}" \
    --long-out "$group_dir/group_ai_long.csv" \
    --wide-out "$group_dir/group_ai_wide.csv"

echo
echo "Completed: ${#success_csvs[@]} subject(s)"
echo "Group long table:  $group_dir/group_ai_long.csv"
echo "Group wide table:  $group_dir/group_ai_wide.csv"
[[ -s "$fail_log" ]] && echo "Failures logged:   $fail_log"
