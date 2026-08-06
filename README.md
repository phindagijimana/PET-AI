# PET-AI: Regional Asymmetry Index for PET

FreeSurfer-native pipeline to compute the regional asymmetry index (AI) of PET
uptake against the `aparc+aseg` parcellation.

**Full pipeline guide:** [PetAI.md](PetAI.md) — workflow, QC, and interpretation.

```
AI = (L - R) / (L + R)      per paired region   (dimensionless, range -1..+1)
```

AI is scale-invariant, so SUVR normalization is intentionally skipped — it does
not affect AI values.

---

## Quick start

```bash
git clone git@github.com:phindagijimana/PET-AI.git && cd PET-AI
chmod +x pet-ai *.sh tests/*.sh

# One-time: containerized FreeSurfer (or use a system install instead)
./pet-ai setup /path/to/license.txt
source ./freesurfer/env.sh

# Structural MRI (~6–12 hr, once per subject)
./pet-ai recon-all sub-001 /path/to/T1w.nii.gz

# Asymmetry index (~2–5 min per subject)
./pet-ai run sub-001 /path/to/pet.nii.gz
```

Result: `$SUBJECTS_DIR/sub-001/stats/pet-ai.csv`

---

## CLI reference

All commands are available through the **`pet-ai`** wrapper or by calling the
underlying scripts directly (equivalent).

```bash
pet-ai help                  # list commands
pet-ai help run              # detailed usage for one command
```

### Commands

| Command | Purpose | Runtime |
|---------|---------|---------|
| `setup` | Bootstrap containerized FreeSurfer 7.4.1 | Minutes (once) |
| `dicom-to-bids` | Convert PET DICOM → BIDS NIfTI + JSON | Minutes |
| `recon-all` | FreeSurfer cortical reconstruction | 6–12 hr / subject |
| `run` | Register PET → T1 and compute AI | ~2–5 min / subject |
| `batch` | Process a subject list + group tables | Sum of subjects |
| `aggregate` | Merge `pet-ai.csv` files into long/wide CSVs | Seconds |
| `compute-ai` | AI from `mri_segstats` output (advanced) | Seconds |
| `test` | Unit tests for `compute_ai.py` | Seconds |

### `pet-ai setup`

```bash
pet-ai setup <license.txt>
source ./freesurfer/env.sh
```

Locates or pulls a FreeSurfer 7.4.1 Apptainer/Singularity image and creates
`freesurfer/bin/` shims for `recon-all`, `bbregister`, `mri_segstats`, and
`mri_info`.

### `pet-ai dicom-to-bids`

```bash
pip install --user pypet2bids pydicom

pet-ai dicom-to-bids [--overwrite] <dicom_dir> <bids_root> <subject_id> [tracer]
# tracer defaults to FDG
```

**Prerequisite:** `dcm2niix4pet` on PATH (`pypet2bids`).

Reads `RadionuclideTotalDose` from DICOM (Bq), converts to MBq, and passes it
as an explicit override to fix a known Bq/MBq labeling issue in dcm2niix.

**Outputs:**

```
<bids_root>/
├── dataset_description.json
├── participants.tsv
├── dicom_to_bids_mapping.csv     # PHI — do not commit
└── <subject_id>/pet/
    ├── <subject_id>_trc-<tracer>_pet.nii.gz
    └── <subject_id>_trc-<tracer>_pet.json
```

### `pet-ai recon-all`

```bash
pet-ai recon-all [--openmp N] [--3T] <subject_id> <t1.nii.gz>
```

Idempotent: skips if `aparc+aseg.mgz` exists; resumes partial runs.

Requires `FREESURFER_HOME` and `SUBJECTS_DIR` (see [Prerequisites](#prerequisites)).

### `pet-ai run`

```bash
pet-ai run [--overwrite] [--t1 <t1.nii.gz>] <subject_id> <pet.nii.gz>
```

| Flag | Description |
|------|-------------|
| `--t1` | Run recon-all first if `aparc+aseg.mgz` is missing |
| `--overwrite` | Replace existing outputs |

Without `--t1`, aborts if recon-all has not been run (avoids accidental 12-hour jobs).

**Per-subject outputs** (under `$SUBJECTS_DIR/<sub>/`):

| Path | Contents |
|------|----------|
| `pet/petint1_6dof.lta` | bbregister rigid transform (PET → T1) |
| `pet/petint1_6dof.mgz` | PET resampled to conformed T1 space |
| `stats/pet-aparc+aseg.txt` | `mri_segstats` per-region mean uptake |
| `stats/pet-ai.csv` | Per-region asymmetry index table |
| `stats/pet-ai.provenance.json` | Versions, checksums, bbregister mincost |

### `pet-ai batch`

```bash
pet-ai batch [--overwrite] <sublist.tsv> <group_out_dir>
```

**Subject list format** (tab-separated, `#` comments allowed):

```tsv
# subject<TAB>pet<TAB>t1 (t1 column optional if recon-all already done)
sub-001	/path/to/pet.nii.gz	/path/to/T1w.nii.gz
sub-002	/path/to/pet.nii.gz
```

**Group outputs** (in `<group_out_dir>/`):

| File | Contents |
|------|----------|
| `group_ai_long.csv` | One row per subject × region |
| `group_ai_wide.csv` | Subjects as rows, regions as columns |
| `batch.log` | Full stdout/stderr per subject |
| `batch.failed.tsv` | Failed subjects (if any) |

Per-subject failures do not abort the batch.

### `pet-ai aggregate`

```bash
pet-ai aggregate \\
  --inputs sub-001/stats/pet-ai.csv sub-002/stats/pet-ai.csv \\
  --long-out group_ai_long.csv \\
  --wide-out group_ai_wide.csv
```

Normally invoked automatically by `pet-ai batch`.

### `pet-ai compute-ai`

```bash
pet-ai compute-ai --stats pet-aparc+aseg.txt --out pet-ai.csv --subject sub-001
```

Low-level step; usually called by `pet-ai run`.

### `pet-ai test`

```bash
pet-ai test
```

Synthetic regression test for `compute_ai.py` only (no FreeSurfer required).

---

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| **FreeSurfer 7.x** | System install or `pet-ai setup` + `source freesurfer/env.sh` |
| **FreeSurfer license** | Required for `recon-all` and `bbregister` |
| **Python 3** | Standard library only for AI scripts |
| **3D PET volume** | `.nii`, `.nii.gz`, or `.mgz`; single frame only |
| **T1 MRI** | For recon-all if `aparc+aseg.mgz` does not exist |
| **pypet2bids + pydicom** | Only for `dicom-to-bids` |

**Activate FreeSurfer:**

```bash
# Option A — system install
source $FREESURFER_HOME/SetUpFreeSurfer.sh
export SUBJECTS_DIR=/path/to/SUBJECTS_DIR

# Option B — containerized (after pet-ai setup)
source ./freesurfer/env.sh
```

---

## Quality control

bbregister **mincost** is written to `pet-ai.provenance.json`:

| mincost | Interpretation |
|---------|----------------|
| < 0.6 | Good alignment |
| 0.6 – 0.7 | Acceptable; verify overlay |
| > 0.7 | Poor alignment — do not trust AI without review |

Visual check:

```bash
freeview $SUBJECTS_DIR/<sub>/mri/orig.mgz \\
         $SUBJECTS_DIR/<sub>/pet/petint1_6dof.mgz:colormap=heat:opacity=0.5
```

---

## Region pairing

Regions are paired by FreeSurfer name prefix:

| Left | Right | Label example |
|------|-------|---------------|
| `Left-` | `Right-` | `Thalamus` |
| `ctx-lh-` | `ctx-rh-` | `ctx-fusiform` |
| `wm-lh-` | `wm-rh-` | `wm-precentral` |

Unpaired structures (brain stem, third ventricle, etc.) are excluded. **49**
paired regions are reported per subject.

---

## Reproducibility

Each run writes `pet-ai.provenance.json` with input MD5 checksums, FreeSurfer
build stamp, git commit, UTC timestamps, and bbregister mincost.

Use the containerized setup (`pet-ai setup`) to pin the FreeSurfer version
across machines.

---

## Limitations

- Single-frame PET only (average 4D data upstream).
- Assumes FDG-like contrast (`bbregister --t2`). For amyloid/tau tracers with
  inverted GM/WM contrast, change `--t2` in `pet_asymmetry.sh`.
- AI quality depends on PET–T1 registration and `aparc+aseg` segmentation.
- Small subcortical and CSF-adjacent regions (ventricles, pallidum) are noisy.
- Absolute `left_mean` / `right_mean` values depend on scanner units; AI itself
  is scale-invariant.

---

## References

If you use this pipeline, please cite the underlying methods:

### Asymmetry index

The normalized asymmetry index `AI = (L − R) / (L + R)` is a standard measure
of hemispheric tracer uptake asymmetry in brain PET, widely used in interictal
FDG-PET and related clinical research:

- Henry TR, Mazziotta JC, Engel J Jr. Interictal metabolic activity in medial
  temporal lobes in intractable temporal lobe epilepsy. *Arch Neurol.*
  1993;50(6):609–615. doi:[10.1001/archneur.1993.00540060037011](https://doi.org/10.1001/archneur.1993.00540060037011)

### FreeSurfer cortical reconstruction (`recon-all`)

- Dale AM, Fischl B, Sereno MI. Cortical surface-based analysis. I. Segmentation
  and surface reconstruction. *NeuroImage.* 1999;9(2):179–194.
  doi:[10.1006/nimg.1998.0395](https://doi.org/10.1006/nimg.1998.0395)

- Fischl B. FreeSurfer. *NeuroImage.* 2012;62(2):774–781.
  doi:[10.1016/j.neuroimage.2012.01.021](https://doi.org/10.1016/j.neuroimage.2012.01.021)

### Anatomical parcellation (`aparc+aseg`)

- Desikan RS, Ségonne F, Fischl B, et al. An automated labeling system for
  subdividing the human cerebral cortex on MRI scans into gyral based regions
  of interest. *NeuroImage.* 2006;31(3):968–980.
  doi:[10.1016/j.neuroimage.2006.01.021](https://doi.org/10.1016/j.neuroimage.2006.01.021)

- Fischl B, Salat DH, Busa E, et al. Whole brain segmentation: automated
  labeling of neuroanatomical structures in the human brain. *Neuron.*
  2002;33(3):341–355.
  doi:[10.1016/S0896-6273(02)00569-X](https://doi.org/10.1016/S0896-6273(02)00569-X)

- Fischl B, van der Kouwe A, Destrieux C, et al. Automatically parcellating
  the human cerebral cortex. *Cereb Cortex.* 2004;14(1):11–22.
  doi:[10.1093/cercor/bhg087](https://doi.org/10.1093/cercor/bhg087)

### PET–MRI registration (`bbregister`)

- Greve DN, Fischl B. Accurate and robust brain image alignment using
  boundary-based registration. *NeuroImage.* 2009;48(1):63–72.
  doi:[10.1016/j.neuroimage.2009.06.035](https://doi.org/10.1016/j.neuroimage.2009.06.035)

### DICOM conversion and BIDS-PET (optional preprocessing)

- Li X, Morgan PS, Ashburner J, Smith J, Norgaard M. The first step for
  neuroimaging data analysis: DICOM to NIfTI conversion. *J Neurosci Methods.*
  2016;264:47–56.
  doi:[10.1016/j.jneumeth.2016.03.001](https://doi.org/10.1016/j.jneumeth.2016.03.001)

- Norgaard M, Hansen HH, Svarer C, et al. PET-BIDS: an extension to the brain
  imaging data structure for positron emission tomography. *NeuroImage.*
  2022;252:119093.
  doi:[10.1016/j.neuroimage.2021.119093](https://doi.org/10.1016/j.neuroimage.2021.119093)

- OpenNeuro PET2BIDS community tools:
  [github.com/openneuropet/PET2BIDS](https://github.com/openneuropet/PET2BIDS)

### Suggested software citation

When describing the pipeline itself, cite this repository:

```bibtex
@software{pet_ai,
  title   = {PET-AI: Regional Asymmetry Index for PET},
  author  = {Ndagijimana, Phineas},
  url     = {https://github.com/phindagijimana/PET-AI},
  year    = {2026}
}
```

---

## License

See repository license file. FreeSurfer requires a separate license from
[MGH](https://surfer.nmr.mgh.harvard.edu/fswiki/License).
