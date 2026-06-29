#!/usr/bin/env python3
"""Aggregate per-subject AI CSVs into long and wide group tables.

Long table:  subject, region, left_seg_id, right_seg_id, left_mean, right_mean, asymmetry_index
Wide table:  one row per subject, one column per region (AI values, dimensionless)
"""

import argparse
import csv


def read_subject_csv(path):
    """Yield dict rows from a per-subject AI CSV produced by compute_ai.py."""
    with open(path, newline="") as f:
        for row in csv.DictReader(f):
            yield row


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--inputs",   nargs="+", required=True, help="per-subject pet-ai.csv files")
    ap.add_argument("--long-out", required=True)
    ap.add_argument("--wide-out", required=True)
    args = ap.parse_args()

    all_rows = []
    regions = set()
    subjects_order = []
    seen_subjects = set()

    for path in args.inputs:
        for row in read_subject_csv(path):
            all_rows.append(row)
            regions.add(row["region"])
            sub = row["subject"]
            if sub not in seen_subjects:
                seen_subjects.add(sub)
                subjects_order.append(sub)

    regions_sorted = sorted(regions)

    with open(args.long_out, "w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["subject", "region", "left_seg_id", "right_seg_id",
                    "left_mean", "right_mean", "asymmetry_index"])
        for r in all_rows:
            w.writerow([r["subject"], r["region"],
                        r.get("left_seg_id", ""), r.get("right_seg_id", ""),
                        r["left_mean"], r["right_mean"], r["asymmetry_index"]])

    wide = {sub: {} for sub in subjects_order}
    for r in all_rows:
        wide[r["subject"]][r["region"]] = r["asymmetry_index"]

    with open(args.wide_out, "w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["subject"] + regions_sorted)
        for sub in subjects_order:
            w.writerow([sub] + [wide[sub].get(reg, "") for reg in regions_sorted])


if __name__ == "__main__":
    main()
