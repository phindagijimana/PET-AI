#!/bin/bash
# PET regional asymmetry index pipeline (single subject).
#
# Pipeline:
#   0. (optional) recon-all or FastSurfer if aparc+aseg.mgz missing AND --t1 supplied.
#   1. Validate inputs and environment.
#   2. bbregister PET -> T1 (FreeSurfer conformed space).
#   3. mri_segstats per-region mean against aparc+aseg.
#   4. compute_ai.py -> per-subject AI CSV.
#   5. Write provenance log (versions, checksums, command, timestamps).
#   6. (optional) Sync deliverables to PET-AI/outputs/<subject>/ and PDF report.
#
# AI = (L - R) / (L + R)  per paired aparc+aseg region (dimensionless, -1..+1).
# Scale-invariant, so SUVR normalization is unnecessary for AI itself.
#
# Usage:
#   ./pet_asymmetry.sh [--overwrite] [--report] [--fastsurfer] [--t1 <t1_nifti>] <subject_id> <pet_nifti>
#
# Requires: FreeSurfer sourced, Python 3.
# Report PDF (--report): pet-ai setup-compute  (or pip install -r requirements-compute.txt)
# If aparc+aseg.mgz is missing and --t1 is not given, the script aborts rather
# than silently triggering a 6-12 hour recon-all (or ~1-2 hr FastSurfer with --fastsurfer).

set -euo pipefail

usage() {
    sed -n '2,20p' "$0" >&2
    exit 2
}

overwrite=0
gen_report=0
use_fastsurfer=0
t1_path=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --overwrite)  overwrite=1; shift ;;
        --report)     gen_report=1; shift ;;
        --fastsurfer) use_fastsurfer=1; shift ;;
        --t1)         t1_path="$2"; shift 2 ;;
        -h|--help)   usage ;;
        --)          shift; break ;;
        -*)          echo "Unknown option: $1" >&2; usage ;;
        *)           break ;;
    esac
done

[[ $# -eq 2 ]] || usage
sub="$1"
pet_src="$2"
ts_start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# ---- Environment checks -------------------------------------------------------
: "${SUBJECTS_DIR:?SUBJECTS_DIR is not set - source FreeSurfer first}"
: "${FREESURFER_HOME:?FREESURFER_HOME is not set - source FreeSurfer first}"

for cmd in bbregister mri_segstats mri_info python3 md5sum; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required command: $cmd" >&2; exit 3; }
done

script_dir="$(cd "$(dirname "$0")" && pwd)"
sub_dir="$SUBJECTS_DIR/$sub"
aparc="$sub_dir/mri/aparc+aseg.mgz"
orig="$sub_dir/mri/orig.mgz"

# ---- Step 0: structural MRI (recon-all or FastSurfer) on demand --------------
structural_method="none"
structural_ran=0
if [[ ! -f "$aparc" ]]; then
    if [[ -z "$t1_path" ]]; then
        echo "Missing $aparc and no --t1 provided." >&2
        echo "Run recon-all or FastSurfer separately, or pass --t1 with the pipeline." >&2
        exit 4
    fi
    if [[ $use_fastsurfer -eq 1 ]]; then
        echo "aparc+aseg.mgz missing - invoking FastSurfer (~1–2 hr on GPU)..."
        "$script_dir/run_fastsurfer.sh" "$sub" "$t1_path"
        structural_method="fastsurfer"
    else
        echo "aparc+aseg.mgz missing - invoking recon-all (this takes hours)..."
        "$script_dir/run_recon_all.sh" "$sub" "$t1_path"
        structural_method="recon-all"
    fi
    structural_ran=1
elif [[ -f "$sub_dir/scripts/recon-all.done" ]]; then
    structural_method="recon-all"
elif [[ -f "$sub_dir/scripts/deep-seg.log" || -f "$sub_dir/mri/aparc.DKTatlas+aseg.deep.mgz" ]]; then
    structural_method="fastsurfer"
else
    structural_method="unknown"
fi

# ---- Input validation ---------------------------------------------------------
[[ -d "$sub_dir" ]] || { echo "Subject not found: $sub_dir" >&2; exit 4; }
[[ -f "$aparc"   ]] || { echo "Missing aparc+aseg.mgz after recon-all step" >&2; exit 4; }
[[ -f "$orig"    ]] || { echo "Missing orig.mgz for $sub" >&2; exit 4; }
[[ -f "$pet_src" ]] || { echo "PET file not found: $pet_src" >&2; exit 4; }

case "$pet_src" in
    *.nii|*.nii.gz|*.mgz) ;;
    *) echo "PET must be .nii, .nii.gz, or .mgz: $pet_src" >&2; exit 4 ;;
esac

nframes="$(mri_info --nframes "$pet_src" 2>/dev/null | tail -n1 | tr -d '[:space:]')"
if [[ "$nframes" != "1" ]]; then
    echo "PET must be a single 3D volume (got nframes=$nframes). Average/select a frame first." >&2
    exit 4
fi

# ---- Output paths -------------------------------------------------------------
pet_dir="$sub_dir/pet"
stats_dir="$sub_dir/stats"
mkdir -p "$pet_dir" "$stats_dir"

pet_in_t1="$pet_dir/petint1_6dof.mgz"
reg_lta="$pet_dir/petint1_6dof.lta"
seg_sum="$stats_dir/pet-aparc+aseg.txt"
ai_csv="$stats_dir/pet-ai.csv"
prov_json="$stats_dir/pet-ai.provenance.json"

for out in "$pet_in_t1" "$reg_lta" "$seg_sum" "$ai_csv" "$prov_json"; do
    if [[ -e "$out" && $overwrite -eq 0 ]]; then
        echo "Output exists: $out (use --overwrite to replace)" >&2
        exit 5
    fi
done

# ---- 1. bbregister PET -> T1 --------------------------------------------------
bbregister \
    --s "$sub" \
    --mov "$pet_src" \
    --reg "$reg_lta" \
    --t2 \
    --o "$pet_in_t1" \
    --6

# bbregister writes a .mincost file beside the legacy .dat companion of the
# .lta (e.g. petint1_6dof.dat.mincost). First column is final cost.
mincost_file="${reg_lta%.lta}.dat.mincost"
bbr_cost="unknown"
[[ -f "$mincost_file" ]] && bbr_cost="$(awk 'NR==1{print $1}' "$mincost_file")"

# ---- 2. mri_segstats per-region mean ------------------------------------------
mri_segstats \
    --ctab "$FREESURFER_HOME/FreeSurferColorLUT.txt" \
    --i "$pet_in_t1" \
    --seg "$aparc" \
    --sum "$seg_sum"

# ---- 3. Compute AI per L/R pair -----------------------------------------------
"$script_dir/run_compute_py.sh" "$script_dir/compute_ai.py" \
    --stats "$seg_sum" \
    --out "$ai_csv" \
    --subject "$sub"

# ---- 4. Provenance log --------------------------------------------------------
ts_end="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
pet_md5="$(md5sum "$pet_src" | awk '{print $1}')"
aparc_md5="$(md5sum "$aparc"  | awk '{print $1}')"
t1_md5="null"
t1_json_path="null"
if [[ -n "$t1_path" && -f "$t1_path" ]]; then
    t1_md5="\"$(md5sum "$t1_path" | awk '{print $1}')\""
    t1_json_path="\"$t1_path\""
fi
fs_version="$(cat "$FREESURFER_HOME/build-stamp.txt" 2>/dev/null || echo unknown)"
py_version="$(python3 --version 2>&1)"
git_commit="$(git -C "$script_dir" rev-parse HEAD 2>/dev/null || echo not-a-git-repo)"
host="$(hostname)"

cat > "$prov_json" <<EOF
{
  "subject": "$sub",
  "pet_input": "$pet_src",
  "pet_input_md5": "$pet_md5",
  "pet_input_nframes": $nframes,
  "aparc_aseg": "$aparc",
  "aparc_aseg_md5": "$aparc_md5",
  "t1_input": $t1_json_path,
  "t1_input_md5": $t1_md5,
  "recon_all_ran_this_invocation": $structural_ran,
  "structural_method": "$structural_method",
  "structural_ran_this_invocation": $structural_ran,
  "freesurfer_build": "$fs_version",
  "python_version": "$py_version",
  "pipeline_git_commit": "$git_commit",
  "host": "$host",
  "command": "$0 $*",
  "bbregister_mincost": "$bbr_cost",
  "timestamp_start_utc": "$ts_start",
  "timestamp_end_utc": "$ts_end",
  "outputs": {
    "pet_in_t1": "$pet_in_t1",
    "registration_lta": "$reg_lta",
    "segstats_sum": "$seg_sum",
    "ai_csv": "$ai_csv"
  }
}
EOF

# ---- 5. Sync deliverables to PET-AI/outputs/<subject>/ ------------------------
out_base="$script_dir/outputs/$sub"
mkdir -p "$out_base/pet" "$out_base/stats"
rsync -a "$pet_dir/" "$out_base/pet/"
for f in pet-ai.csv pet-ai.provenance.json pet-aparc+aseg.txt; do
    [[ -f "$stats_dir/$f" ]] && rsync -a "$stats_dir/$f" "$out_base/stats/"
done

if [[ $gen_report -eq 1 ]]; then
    report_pdf="$("$script_dir/run_compute_py.sh" "$script_dir/clinical_report.py" \
        --ai-csv "$ai_csv" \
        --provenance "$prov_json" \
        --out-dir "$out_base/reports" 2>&1 | tail -n1)"
    echo "Report PDF:        $report_pdf"
fi

echo
echo "Subject:           $sub"
echo "Deliverables:      $out_base/"
echo "bbregister cost:   $bbr_cost   (lower is better; >0.7 is suspect)"
echo "AI table:          $out_base/stats/pet-ai.csv"
echo "Provenance log:    $out_base/stats/pet-ai.provenance.json"
