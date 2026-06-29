#!/bin/bash
# Convert a single PET DICOM series directory to BIDS-PET.
#
# Uses dcm2niix4pet (from pypet2bids) - the OpenNeuro-PET community wrapper
# around dcm2niix, which produces more BIDS-PET-compliant JSON sidecars
# (adds TracerRadionuclide, AttenuationCorrection, ScanStart, InjectionStart,
# ReconMethodParameterUnits, DecayCorrectionFactor; normalizes Units).
#
# Places files under
#     <bids_root>/<subject_id>/pet/<subject_id>_trc-<tracer>_pet.{nii.gz,json}
# and appends a row to <bids_root>/dicom_to_bids_mapping.csv mapping the
# source DICOM path to the BIDS output (with original Patient ID / Name /
# StudyInstanceUID, kept ONLY in this mapping file - never in the BIDS tree).
#
# Idempotent: refuses to overwrite an existing pet/*.nii.gz unless --overwrite.
#
# Usage:
#   ./dicom_to_bids.sh <dicom_dir> <bids_root> <subject_id> [<tracer>]
#   tracer defaults to FDG
#
# Example:
#   ./dicom_to_bids.sh /mnt/nfs/Gugger_Lab/NIR/PET/DICOM/0000F4BD \
#                      Data_PET sub-URMCPET001 FDG

set -euo pipefail

usage() {
    sed -n '2,23p' "$0" >&2
    exit 2
}

overwrite=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --overwrite) overwrite=1; shift ;;
        -h|--help)   usage ;;
        --)          shift; break ;;
        -*)          echo "Unknown option: $1" >&2; usage ;;
        *)           break ;;
    esac
done

[[ $# -ge 3 && $# -le 4 ]] || usage
dicom_dir="$1"
bids_root="$2"
sub="$3"
tracer="${4:-FDG}"

[[ "$sub" =~ ^sub-[A-Za-z0-9]+$ ]] || { echo "Subject ID must match sub-<alnum>: $sub" >&2; exit 4; }
[[ -d "$dicom_dir" ]] || { echo "DICOM dir not found: $dicom_dir" >&2; exit 4; }
command -v dcm2niix4pet >/dev/null || { echo "dcm2niix4pet not on PATH - pip install pypet2bids" >&2; exit 3; }
command -v dcmdump      >/dev/null || { echo "dcmdump not on PATH" >&2; exit 3; }
command -v python3      >/dev/null || { echo "python3 not on PATH" >&2; exit 3; }
python3 -c "import pydicom" 2>/dev/null || { echo "pydicom not installed (pip install pydicom)" >&2; exit 3; }

mkdir -p "$bids_root"

# ---- BIDS root scaffolding (once) --------------------------------------------
dsd="$bids_root/dataset_description.json"
if [[ ! -f "$dsd" ]]; then
    cat > "$dsd" <<EOF
{
  "Name": "URMC PET Asymmetry Index Dataset",
  "BIDSVersion": "1.9.0",
  "DatasetType": "raw"
}
EOF
fi

participants_tsv="$bids_root/participants.tsv"
[[ -f "$participants_tsv" ]] || printf 'participant_id\tsource_dicom_dir\n' > "$participants_tsv"

mapping_csv="$bids_root/dicom_to_bids_mapping.csv"
[[ -f "$mapping_csv" ]] || \
    echo 'subject_id,source_dicom_dir,bids_nifti,bids_json,patient_id,patient_name,study_instance_uid,series_description,n_dicom_files,converted_utc' \
    > "$mapping_csv"

# ---- Capture identifiers from a representative DICOM -------------------------
# Use -print -quit (single find process) instead of `find | head -1` to avoid
# SIGPIPE under `set -o pipefail`.
first_dcm="$(find "$dicom_dir" -type f -not -name '.*' -print -quit)"
[[ -n "$first_dcm" ]] || { echo "No files found under $dicom_dir" >&2; exit 4; }

# Single dcmdump call for all tags of interest; parse each from the captured output.
all_tags="$(dcmdump \
    --search 0008,0060 --search 0008,103E \
    --search 0010,0010 --search 0010,0020 \
    --search 0020,000D \
    "$first_dcm" 2>/dev/null)"

extract_tag() {
    # dcmdump format: "(GGGG,EEEE) VR [VALUE]                # nn, ng Description"
    # Anchor on "(TAG) VR [" so the first '[' matches the dcmdump delimiter, not
    # a literal '[' inside the value (e.g. SeriesDescription "[BR_CTAC] Brain FDG").
    printf '%s\n' "$all_tags" \
        | grep -m1 -F "($1)" \
        | sed -n 's/^([^)]*)[[:space:]]*[A-Za-z][A-Za-z][[:space:]]*\[\(.*\)\][[:space:]]*#.*/\1/p' \
        || true
}

modality="$(extract_tag '0008,0060')"
series_desc="$(extract_tag '0008,103e')"
patient_name="$(extract_tag '0010,0010')"
patient_id="$(extract_tag '0010,0020')"
study_uid="$(extract_tag '0020,000d')"

[[ "$modality" == "PT" ]] || { echo "Modality is '$modality', expected 'PT'" >&2; exit 4; }

n_files="$(find "$dicom_dir" -type f -not -name '.*' | wc -l | tr -d ' ')"

# ---- Output paths ------------------------------------------------------------
pet_dir="$bids_root/$sub/pet"
mkdir -p "$pet_dir"

bids_base="${sub}_trc-${tracer}_pet"
nifti_out="$pet_dir/${bids_base}.nii.gz"
json_out="$pet_dir/${bids_base}.json"

if [[ -e "$nifti_out" && $overwrite -eq 0 ]]; then
    echo "Output already exists: $nifti_out (use --overwrite to replace)" >&2
    exit 5
fi
[[ $overwrite -eq 1 ]] && rm -f "$pet_dir/${bids_base}".*

# ---- Deterministic InjectedRadioactivity override ---------------------------
# DICOM RadionuclideTotalDose (0018,1074) is always in Bq per the DICOM
# standard, but both dcm2niix and dcm2niix4pet copy that raw value into the
# JSON while labeling the units "MBq" (BIDS-PET required). Pre-read the
# DICOM, convert Bq -> MBq, pass as an explicit override so the JSON is
# correct regardless of what the converter would have written.
injected_mbq="$(python3 - "$first_dcm" <<'PY'
import sys, pydicom
ds = pydicom.dcmread(sys.argv[1], stop_before_pixels=True)
seq = ds.get((0x0054, 0x0016))  # RadiopharmaceuticalInformationSequence
if seq is not None and len(seq.value) > 0:
    dose = seq.value[0].get((0x0018, 0x1074))  # RadionuclideTotalDose, Bq
    if dose is not None and dose.value is not None:
        print(f"{float(dose.value) / 1e6:.4f}")
PY
)"

kwargs_args=()
if [[ -n "$injected_mbq" ]]; then
    kwargs_args+=(--kwargs "InjectedRadioactivity=$injected_mbq")
else
    cat >&2 <<WARN

================================================================
WARNING: RadionuclideTotalDose (DICOM 0018,1074) not found.
  Subject: $sub
  Source:  $dicom_dir
  InjectedRadioactivity will be whatever dcm2niix4pet writes
  (likely raw Bq mislabeled as MBq). Verify and override
  manually before downstream analysis. The conversion will
  proceed; this is a warning, not an error.
================================================================

WARN
fi

# ---- dcm2niix4pet conversion -------------------------------------------------
# dcm2niix4pet derives the BIDS basename from the destination path's
# sub-XXX[/ses-XXX]/pet/ layout. JSON sidecars are anonymized by underlying
# dcm2niix (-ba y is the default). --silent suppresses verbose logs.
# Positional <dicom_dir> must precede --kwargs because --kwargs uses nargs='*'
# and will otherwise consume the positional as another key=value pair.
dcm2niix4pet \
    --silent \
    --trc "$tracer" \
    -d "$pet_dir" \
    "$dicom_dir" \
    "${kwargs_args[@]}" >/dev/null

[[ -f "$nifti_out" ]] || { echo "dcm2niix4pet did not produce $nifti_out" >&2; exit 6; }

# ---- Update participants.tsv (append if subject not yet listed) --------------
if ! grep -qP "^${sub}\t" "$participants_tsv"; then
    printf '%s\t%s\n' "$sub" "$dicom_dir" >> "$participants_tsv"
fi

# ---- Append to DICOM->BIDS mapping CSV --------------------------------------
csv_escape() {
    # Quote field if it contains comma, quote, or newline; double internal quotes.
    local s="$1"
    if [[ "$s" == *,* || "$s" == *\"* || "$s" == *$'\n'* ]]; then
        printf '"%s"' "${s//\"/\"\"}"
    else
        printf '%s' "$s"
    fi
}

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
    csv_escape "$sub";          printf ','
    csv_escape "$dicom_dir";    printf ','
    csv_escape "$nifti_out";    printf ','
    csv_escape "$json_out";     printf ','
    csv_escape "$patient_id";   printf ','
    csv_escape "$patient_name"; printf ','
    csv_escape "$study_uid";    printf ','
    csv_escape "$series_desc";  printf ','
    csv_escape "$n_files";      printf ','
    csv_escape "$ts";           printf '\n'
} >> "$mapping_csv"

echo "Converted: $sub"
echo "  NIfTI:   $nifti_out"
echo "  JSON:    $json_out"
echo "  Mapping: $mapping_csv"
