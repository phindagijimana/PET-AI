# PET-AI: Regional Asymmetry Index for PET

FreeSurfer-native pipeline to compute the regional asymmetry index (AI) of PET
uptake against the `aparc+aseg` parcellation.

**Full pipeline guide:** [PetAI.md](PetAI.md) — overview, workflow, QC, and
interpretation for new users.

```
AI = (L - R) / (L + R)      per paired region   (dimensionless, range -1..+1)
```

AI is scale-invariant, so SUVR normalization is intentionally skipped — it does
not affect AI values.

## Prerequisites

- FreeSurfer (sourced; sets `FREESURFER_HOME` and `SUBJECTS_DIR`)
- Python 3 (standard library only)
- A **3D** PET volume (`.nii`, `.nii.gz`, or `.mgz`). 4D dynamic PET must be
  averaged or reduced to a single frame upstream.
- Either: `recon-all` already complete for the subject
  (`$SUBJECTS_DIR/<sub>/mri/aparc+aseg.mgz` exists),
  **or** a T1 NIfTI so the pipeline can run recon-all on demand.

## DICOM → BIDS conversion

Convert a PET DICOM series directory to BIDS-PET using
[`dcm2niix4pet`](https://github.com/openneuropet/PET2BIDS) (the OpenNeuro-PET
community wrapper around dcm2niix). The JSON sidecar is anonymized by the
underlying dcm2niix (no PatientName/BirthDate/etc.); the source DICOM path and
original identifiers are written ONLY to a mapping CSV, never into the BIDS
tree.

Prereqs:

```bash
pip install --user pypet2bids        # provides dcm2niix4pet
```

The script additionally reads `RadionuclideTotalDose` (DICOM tag `(0018,1074)`,
always in Bq per the DICOM standard) with pydicom, converts to MBq, and passes
the value as an explicit `--kwargs InjectedRadioactivity=<MBq>` override to
`dcm2niix4pet`. This works around a known issue in both dcm2niix and
dcm2niix4pet where the value is copied as-is (Bq) while
`InjectedRadioactivityUnits` is labeled `"MBq"` per the BIDS-PET spec.

```bash
./dicom_to_bids.sh <dicom_dir> <bids_root> <subject_id> [<tracer>]

# Example:
./dicom_to_bids.sh /mnt/nfs/Gugger_Lab/NIR/PET/DICOM/0000F4BD \
                   Data_PET sub-URMCPET001 FDG
```

Outputs:

```
Data_PET/
├── dataset_description.json
├── participants.tsv
├── dicom_to_bids_mapping.csv          # PHI - kept out of git via .gitignore
└── sub-URMCPET001/
    └── pet/
        ├── sub-URMCPET001_trc-FDG_pet.nii.gz
        └── sub-URMCPET001_trc-FDG_pet.json
```

`Data_PET/` is `.gitignore`d because the mapping CSV contains the original
Patient ID and Name — never commit it.

## recon-all (cortical reconstruction)

Standalone, idempotent. Skips if `aparc+aseg.mgz` already exists; resumes if
the subject dir is partial.

```bash
./run_recon_all.sh [--openmp N] [--3T] <subject_id> /path/to/t1.nii.gz
```

**Runtime: 6-12 hours per subject.** Run on a cluster when possible.

## Single subject

If recon-all is already complete:

```bash
source $FREESURFER_HOME/SetUpFreeSurfer.sh
./pet_asymmetry.sh <subject_id> /path/to/pet.nii.gz
```

If you also want recon-all run automatically when `aparc+aseg.mgz` is missing:

```bash
./pet_asymmetry.sh --t1 /path/to/t1.nii.gz <subject_id> /path/to/pet.nii.gz
```

Without `--t1`, the script refuses to start if `aparc+aseg.mgz` is missing
rather than silently kicking off a 12-hour job.

Outputs (under `$SUBJECTS_DIR/<sub>/`):

| Path                                    | Contents                                  |
|-----------------------------------------|-------------------------------------------|
| `pet/petint1_6dof.lta`                  | bbregister rigid transform PET -> T1      |
| `pet/petint1_6dof.mgz`                  | PET resampled into conformed T1 space     |
| `stats/pet-aparc+aseg.txt`              | mri_segstats per-region summary           |
| `stats/pet-ai.csv`                      | Per-region AI table                       |
| `stats/pet-ai.provenance.json`          | Versions, checksums, command, timestamps  |

## Batch

Input is a TSV with 2 or 3 columns, tab-separated (`#` comments allowed):

```
<subject_id>    <pet_nifti>                       # recon-all assumed complete
<subject_id>    <pet_nifti>    <t1_nifti>         # recon-all run on demand
```

```bash
./pet_asymmetry_batch.sh sublist.tsv /path/to/group_out
```

Aggregated outputs:

| Path                          | Contents                                            |
|-------------------------------|-----------------------------------------------------|
| `group_ai_long.csv`           | One row per subject x region                        |
| `group_ai_wide.csv`           | Rows = subjects, columns = regions, values = AI     |
| `batch.log`                   | Per-subject stdout/stderr                           |
| `batch.failed.tsv`            | Subjects that failed (subject, pet, return code)    |

Per-subject failures do not abort the batch.

## Quality control

The pipeline writes the bbregister mincost to the provenance log. **Lower is
better; values above ~0.7 typically indicate a poor PET -> T1 alignment.**
Always visually inspect at least one subject before trusting batch output:

```bash
freeview $SUBJECTS_DIR/<sub>/mri/orig.mgz \
         $SUBJECTS_DIR/<sub>/pet/petint1_6dof.mgz:colormap=heat:opacity=0.5
```

## Region pairing

Regions are paired by name prefix in the FreeSurfer color LUT:

- `Left-X` <-> `Right-X` (subcortical)
- `ctx-lh-X` <-> `ctx-rh-X` (cortical gyri)
- `wm-lh-X` <-> `wm-rh-X` (subcortical white matter)

Unpaired structures (Brain-Stem, CSF, ventricles, optic chiasm, etc.) are
dropped silently.

## Tests

```bash
./tests/test_compute_ai.sh
```

Synthetic regression test for `compute_ai.py` only — does not exercise
`bbregister` or `mri_segstats` (those require FreeSurfer and real data).

## Reproducibility

Every run writes `pet-ai.provenance.json` with:
- Input PET path + MD5
- aparc+aseg path + MD5
- T1 path + MD5 (when recon-all was triggered by the run)
- Flag indicating whether recon-all ran in this invocation
- FreeSurfer build stamp
- Python version
- Pipeline git commit hash
- Hostname, full command, UTC start/end timestamps
- bbregister mincost

For full reproducibility across hosts, wrap execution in a FreeSurfer container
(Docker/Singularity) so the build stamp is constant.

## Limitations

- Single-frame PET only (no 4D handling).
- Assumes FDG-like contrast (`bbregister --t2`). For amyloid/tau tracers with
  inverted contrast, edit the `--t2` flag in `pet_asymmetry.sh`.
- bbregister can fail silently; always QC at least one subject visually.
- `mri_segstats` column layout is assumed stable across FreeSurfer versions
  (verified for FS 6/7). Parsing breaks if columns shift.
