#!/usr/bin/env python3
"""Compute regional asymmetry index from an mri_segstats --sum file.

    AI = (L - R) / (L + R)        (dimensionless, range -1..+1)

Pairs FreeSurfer aparc+aseg regions by name prefix:
    Left-X     <-> Right-X
    ctx-lh-X   <-> ctx-rh-X
    wm-lh-X    <-> wm-rh-X

Output CSV columns:
    subject, region, left_seg_id, right_seg_id, left_mean, right_mean, asymmetry_index
"""

import argparse
import csv


PAIR_PREFIXES = [
    ("Left-",   "Right-",  ""),
    ("ctx-lh-", "ctx-rh-", "ctx-"),
    ("wm-lh-",  "wm-rh-",  "wm-"),
]


def parse_segstats(path):
    """Yield (seg_id, struct_name, mean) per region row.

    Column layout (mri_segstats --sum):
        Index SegId NVoxels Volume_mm3 StructName Mean StdDev Min Max Range
    """
    with open(path) as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            parts = line.split()
            if len(parts) < 6:
                continue
            try:
                seg_id = int(parts[1])
                mean = float(parts[5])
            except ValueError:
                continue
            yield seg_id, parts[4], mean


def pair_key(name):
    """Return (region_label, side) or None if the region has no L/R counterpart."""
    for left_pfx, right_pfx, out_pfx in PAIR_PREFIXES:
        if name.startswith(left_pfx):
            return out_pfx + name[len(left_pfx):], "L"
        if name.startswith(right_pfx):
            return out_pfx + name[len(right_pfx):], "R"
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--stats",   required=True, help="mri_segstats --sum file")
    ap.add_argument("--out",     required=True, help="output CSV path")
    ap.add_argument("--subject", default="",    help="subject ID to embed in output rows")
    args = ap.parse_args()

    by_region = {}  # region -> {"L": (seg_id, mean), "R": (seg_id, mean)}
    for seg_id, name, mean in parse_segstats(args.stats):
        key = pair_key(name)
        if key is None:
            continue
        region, side = key
        by_region.setdefault(region, {})[side] = (seg_id, mean)

    with open(args.out, "w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["subject", "region", "left_seg_id", "right_seg_id",
                    "left_mean", "right_mean", "asymmetry_index"])
        for region in sorted(by_region):
            sides = by_region[region]
            if "L" not in sides or "R" not in sides:
                continue
            L_id, L = sides["L"]
            R_id, R = sides["R"]
            denom = L + R
            ai = (L - R) / denom if denom != 0 else float("nan")
            w.writerow([args.subject, region, L_id, R_id,
                        f"{L:.6f}", f"{R:.6f}", f"{ai:.4f}"])


if __name__ == "__main__":
    main()
