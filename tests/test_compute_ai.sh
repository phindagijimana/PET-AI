#!/bin/bash
# Synthetic regression test for compute_ai.py.
# Validates parsing, L/R pairing across all three prefix families,
# unpaired-region filtering, and zero-denominator handling.
#
# Does NOT test bbregister or mri_segstats - those require FreeSurfer + real data.

set -euo pipefail

test_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$test_dir/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# ---- Case 1: basic L/R pairs + unpaired filter -------------------------------
python3 "$repo_dir/compute_ai.py" \
    --stats "$test_dir/fixture_segstats.txt" \
    --out   "$tmp_dir/case1.csv" \
    --subject "sub-test"

# Hippocampus  L=10 R=8  -> AI = (10-8)/(10+8) = 0.1111
# Thalamus     L=R=5     -> AI = 0
# precentral   L=6 R=10  -> AI = (6-10)/(6+10) = -0.25
# Amygdala (no R)    -> dropped
# Brain-Stem (no L/R)-> dropped
grep -q '^sub-test,Hippocampus,17,53,10.000000,8.000000,0.1111$'         "$tmp_dir/case1.csv" || fail "Hippocampus row wrong"
grep -q '^sub-test,Thalamus-Proper,10,49,5.000000,5.000000,0.0000$'      "$tmp_dir/case1.csv" || fail "Thalamus row wrong"
grep -q '^sub-test,ctx-precentral,1024,2024,6.000000,10.000000,-0.2500$' "$tmp_dir/case1.csv" || fail "precentral row wrong"
grep -q 'Amygdala'  "$tmp_dir/case1.csv" && fail "unpaired Amygdala should be filtered"
grep -q 'Brain-Stem' "$tmp_dir/case1.csv" && fail "unpaired Brain-Stem should be filtered"

# Row count = header + 3 paired regions
[[ "$(wc -l < "$tmp_dir/case1.csv")" == "4" ]] || fail "case1 row count != 4"

# ---- Case 2: wm prefix + zero-denominator ------------------------------------
python3 "$repo_dir/compute_ai.py" \
    --stats "$test_dir/fixture_edge.txt" \
    --out   "$tmp_dir/case2.csv"

grep -q '^,wm-superiorfrontal,3028,4028,4.000000,6.000000,-0.2000$' "$tmp_dir/case2.csv" || fail "wm prefix row wrong"
grep -q '^,Hippocampus,17,53,0.000000,0.000000,nan$'                "$tmp_dir/case2.csv" || fail "zero-denom should yield nan"

echo "PASS: compute_ai.py - parsing, pairing, edge cases"

# ---- Case 3: aggregate_ai.py wide + long tables ------------------------------
sub_a="$tmp_dir/sub-a.csv"
sub_b="$tmp_dir/sub-b.csv"
cat > "$sub_a" <<EOF
subject,region,left_seg_id,right_seg_id,left_mean,right_mean,asymmetry_index
sub-a,Hippocampus,17,53,10.0,8.0,0.1111
sub-a,Thalamus-Proper,10,49,5.0,5.0,0.0000
EOF
cat > "$sub_b" <<EOF
subject,region,left_seg_id,right_seg_id,left_mean,right_mean,asymmetry_index
sub-b,Hippocampus,17,53,7.0,9.0,-0.1250
sub-b,ctx-precentral,1024,2024,6.0,10.0,-0.2500
EOF

python3 "$repo_dir/aggregate_ai.py" \
    --inputs "$sub_a" "$sub_b" \
    --long-out "$tmp_dir/long.csv" \
    --wide-out "$tmp_dir/wide.csv"

# Long table: header + 4 data rows
[[ "$(wc -l < "$tmp_dir/long.csv")" == "5" ]] || fail "long table row count != 5"

# Wide table: subjects appear in input order; regions sorted; missing cells empty
read -r wide_header < "$tmp_dir/wide.csv"
[[ "$wide_header" == "subject,Hippocampus,Thalamus-Proper,ctx-precentral" ]] \
    || fail "wide header wrong: $wide_header"
grep -q '^sub-a,0.1111,0.0000,$'        "$tmp_dir/wide.csv" || fail "sub-a wide row wrong"
grep -q '^sub-b,-0.1250,,-0.2500$'      "$tmp_dir/wide.csv" || fail "sub-b wide row wrong"

echo "PASS: aggregate_ai.py - long + wide tables, missing-region handling"
