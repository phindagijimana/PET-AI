# PetAI Pipeline Guide

This document explains the **PET-AI** pipeline from start to finish: what it
does, why, how the pieces fit together, and how to run it. No prior knowledge
of this repository is assumed.

For CLI reference and paper citations, see [README.md](README.md).

All pipeline steps can be run through the unified **`pet-ai`** command:

```bash
./pet-ai help              # list commands
./pet-ai help run          # usage for one command
```

---

## What problem does this solve?

Brain PET scans show how much radiotracer has accumulated in each part of the
brain. In many clinical and research settings we care not just about *how much*
uptake there is, but whether uptake is **symmetric between the left and right
hemisphere**.

This pipeline:

1. Aligns a PET scan to the subject's structural MRI (T1).
2. Uses FreeSurfer's standard brain atlas (`aparc+aseg`) to divide the brain
   into named regions.
3. Computes a **regional asymmetry index (AI)** for every left/right region pair.

The result is a table of AI values — one row per region per subject — ready for
QC, statistics, or group comparison.

---

## The asymmetry index (AI)

For each paired region (e.g. left thalamus vs right thalamus):

```
AI = (L − R) / (L + R)
```

where **L** and **R** are the mean PET intensity in the left and right halves
of that region.

| AI value | Meaning |
|----------|---------|
| **0** | Perfect symmetry |
| **+0.05** | Left uptake ~5% higher than right (relative to the sum) |
| **−0.10** | Right uptake ~10% higher than left |
| **+1 / −1** | Theoretical extremes (one side has all the signal) |

Properties:

- **Dimensionless** — values are comparable across subjects regardless of injected dose.
- **Scale-invariant** — SUVR or other global normalization is **not** applied and
  **not needed** for AI. Multiplying all voxels by the same constant cancels out.
- **Range** — always between −1 and +1 (when both sides have positive uptake).

---

## Pipeline overview

At a high level, data flows through four stages:

```mermaid
flowchart LR
    A[DICOM or NIfTI PET] --> B[BIDS PET optional]
    C[T1 MRI] --> D[FreeSurfer recon-all]
    B --> E[bbregister PET to T1]
    D --> E
    E --> F[mri_segstats per region]
    F --> G[compute AI]
    G --> H[pet-ai.csv]
    H --> I[Group tables optional]
```

### Stage 0 — Prepare data (optional)

| Input | Tool | Output |
|-------|------|--------|
| Raw PET DICOM folder | `dicom_to_bids.sh` | BIDS PET NIfTI + JSON sidecar |
| T1 NIfTI | — | Used directly by FreeSurfer |

You can skip DICOM conversion if you already have NIfTI or MGZ PET volumes.

### Stage 1 — Structural brain model (FreeSurfer `recon-all`)

FreeSurfer reconstructs the cortex and produces **`aparc+aseg.mgz`**: a 3D label
map where every voxel is assigned a brain region (hippocampus, putamen, each
cortical gyrus, etc.).

- **Runtime:** ~6–12 hours per subject.
- **Required once** per subject; results are reused for any future PET scan on
  the same T1.
- Script: `run_recon_all.sh` (or triggered automatically by `pet_asymmetry.sh`
  when `--t1` is supplied).

### Stage 2 — Register PET to T1 (`bbregister`)

PET and MRI are acquired on different scanners or at different times, so they
must be aligned. **Boundary-Based Registration (BBR)** uses the cortical surface
from FreeSurfer to rigidly register the PET volume into T1 space.

- **6 degrees of freedom** (3 translations + 3 rotations).
- Output: `pet/petint1_6dof.mgz` (PET in T1 space) and `pet/petint1_6dof.lta`
  (transform file).
- Uses `--t2` contrast mode, appropriate for **FDG** (gray matter brighter than
  white matter).

### Stage 3 — Regional mean uptake (`mri_segstats`)

The registered PET volume is sampled inside each label from `aparc+aseg.mgz`.
FreeSurfer writes a summary table with the **mean intensity** per region.

### Stage 4 — Compute AI (`compute_ai.py`)

Left and right counterparts are paired by name (e.g. `Left-Thalamus` ↔
`Right-Thalamus`, `ctx-lh-fusiform` ↔ `ctx-rh-fusiform`) and AI is calculated.
Results are written to `stats/pet-ai.csv`.

---

## Repository layout

```
PET-AI/
├── pet-ai                    ← unified CLI (start here)
├── PetAI.md                  ← this guide
├── README.md                 ← CLI reference + paper citations
│
├── dicom_to_bids.sh          ← DICOM → BIDS-PET conversion
├── run_recon_all.sh          ← FreeSurfer recon-all wrapper
├── pet_asymmetry.sh          ← single-subject AI pipeline
├── pet_asymmetry_batch.sh    ← batch runner + group aggregation
├── compute_ai.py             ← AI calculation from segstats output
├── aggregate_ai.py           ← combine subject CSVs into group tables
├── freesurfer_setup.sh       ← optional containerized FreeSurfer bootstrap
│
├── freesurfer/               ← created by freesurfer_setup.sh
│   ├── env.sh                ← source this to activate FreeSurfer
│   ├── bin/                  ← shim commands (recon-all, bbregister, …)
│   └── SUBJECTS_DIR/         ← default FreeSurfer subject directory
│
└── tests/
    └── test_compute_ai.sh    ← unit test for compute_ai.py
```

Per-subject outputs live under `$SUBJECTS_DIR/<subject_id>/`:

```
$SUBJECTS_DIR/sub-001/
├── mri/
│   ├── orig.mgz              ← T1 (FreeSurfer conformed)
│   └── aparc+aseg.mgz        ← region label map (from recon-all)
├── pet/
│   ├── petint1_6dof.mgz      ← PET registered to T1
│   ├── petint1_6dof.lta      ← registration transform
│   └── petint1_6dof.log      ← bbregister log
└── stats/
    ├── pet-aparc+aseg.txt    ← per-region mean uptake
    ├── pet-ai.csv            ← asymmetry index table  ★ main result
    └── pet-ai.provenance.json← run metadata for reproducibility
```

---

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| **FreeSurfer 7.x** | Native install *or* container via `freesurfer_setup.sh` |
| **FreeSurfer license** | Required for recon-all and bbregister |
| **Python 3** | Standard library only for AI scripts |
| **3D PET volume** | `.nii`, `.nii.gz`, or `.mgz`; must be a single frame |
| **T1 MRI** | Needed for recon-all if not already done |
| **dcm2niix4pet** | Only for `dicom_to_bids.sh` (`pip install pypet2bids`) |

### Activate FreeSurfer

**Option A — system install:**

```bash
source $FREESURFER_HOME/SetUpFreeSurfer.sh
export SUBJECTS_DIR=/path/to/your/SUBJECTS_DIR
```

**Option B — containerized (recommended for reproducibility):**

```bash
./freesurfer_setup.sh /path/to/license.txt
source ./freesurfer/env.sh
```

This creates wrapper scripts in `freesurfer/bin/` that run FreeSurfer inside an
Apptainer/Singularity image (FreeSurfer 7.4.1).

---

## Step-by-step: from scratch to AI table

### 1. Convert DICOM to BIDS (optional)

```bash
pip install --user pypet2bids pydicom

./dicom_to_bids.sh /path/to/dicom/folder \
                   /path/to/bids_root \
                   sub-001 \
                   FDG
```

Produces:

```
bids_root/sub-001/pet/sub-001_trc-FDG_pet.nii.gz
bids_root/sub-001/pet/sub-001_trc-FDG_pet.json
```

The JSON sidecar records tracer, units, reconstruction method, etc. A separate
mapping CSV links the BIDS output back to the original DICOM identifiers (PHI —
never commit this file).

### 2. Run FreeSurfer recon-all

If `aparc+aseg.mgz` does not yet exist for the subject:

```bash
source ./freesurfer/env.sh   # or your FreeSurfer setup

./run_recon_all.sh sub-001 /path/to/sub-001_T1w.nii.gz
```

Options:

- `--openmp N` — use N CPU threads (default: FreeSurfer default).
- `--3T` — pass `-3T` to recon-all for 3 Tesla scans.

The script is **idempotent**: it skips if `aparc+aseg.mgz` already exists, or
resumes if a partial subject directory is found.

### 3. Run the AI pipeline (single subject)

When recon-all is already complete:

```bash
./pet_asymmetry.sh sub-001 /path/to/pet.nii.gz
```

To also trigger recon-all when needed:

```bash
./pet_asymmetry.sh --t1 /path/to/t1.nii.gz sub-001 /path/to/pet.nii.gz
```

Without `--t1`, the script **refuses to start** if `aparc+aseg.mgz` is missing
rather than silently launching a 12-hour job.

Other flags:

- `--overwrite` — replace existing outputs.

Expected console output at the end:

```
Subject:           sub-001
bbregister cost:   0.568   (lower is better; >0.7 is suspect)
AI table:          .../stats/pet-ai.csv
Provenance log:    .../stats/pet-ai.provenance.json
```

### 4. Run a batch of subjects

Create a tab-separated subject list (`batch_sublist.tsv`):

```tsv
# subject<TAB>pet<TAB>t1 (t1 column optional if recon-all already done)
sub-001	/path/to/sub-001_pet.nii.gz	/path/to/sub-001_T1w.nii.gz
sub-002	/path/to/sub-002_pet.nii.gz
```

Run:

```bash
source ./freesurfer/env.sh
./pet_asymmetry_batch.sh batch_sublist.tsv batch_out/
```

Batch outputs:

| File | Description |
|------|-------------|
| `batch_out/group_ai_long.csv` | All subjects × all regions (long format) |
| `batch_out/group_ai_wide.csv` | Subjects as rows, regions as columns |
| `batch_out/batch.log` | Full log for every subject |
| `batch_out/batch.failed.tsv` | Subjects that failed (if any) |

Per-subject failures are logged but **do not stop** the rest of the batch.

---

## Output format: `pet-ai.csv`

Each row is one left/right region pair:

| Column | Description |
|--------|-------------|
| `subject` | Subject ID |
| `region` | Region name without side prefix (e.g. `Thalamus`, `ctx-fusiform`) |
| `left_seg_id` | FreeSurfer label ID for the left structure |
| `right_seg_id` | FreeSurfer label ID for the right structure |
| `left_mean` | Mean PET intensity in the left region |
| `right_mean` | Mean PET intensity in the right region |
| `asymmetry_index` | AI = (L − R) / (L + R) |

Example:

```csv
subject,region,left_seg_id,right_seg_id,left_mean,right_mean,asymmetry_index
sub-001,Thalamus,10,49,16075.664100,15907.273400,0.0053
sub-001,ctx-fusiform,1007,2007,14036.684600,13895.305700,0.0051
sub-001,Hippocampus,17,53,12948.723600,12732.798800,0.0084
```

**49 region pairs** are reported per subject (15 subcortical + 34 cortical).
Unpaired structures (brain stem, third ventricle, etc.) are excluded.

---

## Which regions are paired?

FreeSurfer names structures with a side prefix. The pipeline pairs them as:

| Left prefix | Right prefix | Example region label |
|-------------|--------------|----------------------|
| `Left-` | `Right-` | `Thalamus` |
| `ctx-lh-` | `ctx-rh-` | `ctx-fusiform` |
| `wm-lh-` | `wm-rh-` | `wm-precentral` |

Structures without a left/right counterpart (e.g. `Brain-Stem`, `3rd-Ventricle`)
are silently skipped.

---

## Quality control

Always inspect at least one subject before trusting batch results.

### 1. Check registration cost

Every run records **bbregister mincost** in `pet-ai.provenance.json` and on the
console.

| mincost | Interpretation |
|---------|----------------|
| **< 0.6** | Good alignment |
| **0.6 – 0.7** | Acceptable; visual check recommended |
| **> 0.7** | Poor alignment — review overlay before using AI values |

### 2. Visual overlay

```bash
freeview $SUBJECTS_DIR/sub-001/mri/orig.mgz \
         $SUBJECTS_DIR/sub-001/pet/petint1_6dof.mgz:colormap=heat:opacity=0.5
```

Confirm that PET signal follows gray-matter anatomy and that left/right
structures align with the T1.

### 3. Sanity-check uptake hierarchy (FDG)

For FDG, you generally expect:

```
cortex / subcortical gray matter  >  white matter  >  ventricles / CSF
```

If ventricles have higher uptake than cortex, registration or units may be wrong.

### 4. Sanity-check AI magnitudes

In healthy brains, most cortical regions have **|AI| < 0.05**. Larger values in
specific regions may reflect real pathology, partial-volume effects, or
registration error — especially in small structures (pallidum, temporal pole)
and CSF-adjacent regions (ventricles, choroid plexus).

Consider excluding noisy regions from group analyses:

- `Lateral-Ventricle`, `Inf-Lat-Vent`, `choroid-plexus`, `vessel`

---

## Interpreting results

**Positive AI** → left hemisphere has higher uptake in that region.

**Negative AI** → right hemisphere has higher uptake.

Because AI is relative, compare:

- **Within subject** — which regions deviate most from symmetry?
- **Across subjects** — use `group_ai_wide.csv` for group stats or plotting.
- **Against expectations** — focal asymmetry in FDG may indicate stroke, tumor,
  epilepsy focus, neurodegeneration, etc., depending on the clinical context.

Do not over-interpret a single region in isolation. Cross-check with the
registration overlay and the raw `left_mean` / `right_mean` values.

---

## Reproducibility

Each run writes `stats/pet-ai.provenance.json` containing:

- Input PET and T1 paths + MD5 checksums
- `aparc+aseg.mgz` path + MD5
- Whether recon-all ran in this invocation
- FreeSurfer build stamp, Python version, git commit
- Hostname, full command, UTC timestamps
- bbregister mincost

For identical results across machines, use the containerized FreeSurfer setup
(`freesurfer_setup.sh`) so the FreeSurfer version is pinned.

---

## Scripts reference

All commands are available via **`pet-ai <command>`** (see README.md) or by
calling the underlying scripts directly:

| `pet-ai` command | Script | Purpose |
|------------------|--------|---------|
| `setup` | `freesurfer_setup.sh` | Bootstrap containerized FreeSurfer 7.4.1 |
| `dicom-to-bids` | `dicom_to_bids.sh` | Convert PET DICOM → BIDS NIfTI + JSON |
| `recon-all` | `run_recon_all.sh` | FreeSurfer cortical reconstruction (6–12 hr) |
| `run` | `pet_asymmetry.sh` | Full single-subject pipeline → `pet-ai.csv` |
| `batch` | `pet_asymmetry_batch.sh` | Run many subjects + aggregate group CSVs |
| `compute-ai` | `compute_ai.py` | Compute AI from `mri_segstats` output |
| `aggregate` | `aggregate_ai.py` | Build long/wide group tables |
| `test` | `tests/test_compute_ai.sh` | Regression test for `compute_ai.py` |

---

## Running tests

The included test validates AI arithmetic on synthetic data (no FreeSurfer needed):

```bash
./tests/test_compute_ai.sh
```

This does **not** test `bbregister` or `mri_segstats` — those require FreeSurfer
and real imaging data.

---

## Limitations and caveats

| Topic | Detail |
|-------|--------|
| **Single-frame PET only** | 4D dynamic PET must be averaged or reduced to one 3D volume before running. |
| **FDG contrast assumed** | `bbregister --t2` treats gray matter as brighter. For amyloid/tau tracers with inverted contrast, change the flag in `pet_asymmetry.sh`. |
| **Registration quality** | Bad PET–T1 alignment directly affects regional means. Always QC mincost and overlays. |
| **Parcellation quality** | AI is only as accurate as FreeSurfer's `aparc+aseg` segmentation. |
| **Small regions** | Subcortical and anterior temporal regions are sensitive to partial-volume effects. |
| **No SUVR normalization** | Intentionally omitted — AI is scale-invariant. Absolute `left_mean`/`right_mean` values depend on scanner/units and are not directly comparable across sites without harmonization. |
| **FreeSurfer version** | `mri_segstats` column parsing assumes the standard FS 6/7 layout. |

---

## Quick-start cheat sheet

```bash
# One-time setup
./pet-ai setup /path/to/license.txt
source ./freesurfer/env.sh

# Structural MRI (once per subject, ~6–12 hr)
./pet-ai recon-all sub-001 /path/to/T1w.nii.gz

# AI pipeline (~2–5 min per subject after recon-all)
./pet-ai run sub-001 /path/to/pet.nii.gz

# Batch
./pet-ai batch my_subjects.tsv batch_out/

# Visual QC
freeview $SUBJECTS_DIR/sub-001/mri/orig.mgz \
         $SUBJECTS_DIR/sub-001/pet/petint1_6dof.mgz:colormap=heat:opacity=0.5
```

---

## References

See the [References](README.md#references) section in README.md for papers to
cite when using this pipeline (asymmetry index, FreeSurfer, Desikan atlas,
bbregister, BIDS-PET, dcm2niix).

## Further reading

- [FreeSurfer wiki — recon-all](https://surfer.nmr.mgh.harvard.edu/fswiki/recon-all)
- [FreeSurfer bbregister](https://surfer.nmr.mgh.harvard.edu/fswiki/bbregister)
- [BIDS-PET specification](https://bids-specification.readthedocs.io/en/stable/modality-specific-files/positron-emission-tomography.html)
- [OpenNeuro PET2BIDS / dcm2niix4pet](https://github.com/openneuropet/PET2BIDS)
