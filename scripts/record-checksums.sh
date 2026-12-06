#!/usr/bin/env bash
# Record the checksums of a finished results/table.txt as the expectations that
# scripts/run.sh compares future runs against.
#
#   ./scripts/record-checksums.sh                  # table.txt -> checksums.txt
#   ./scripts/record-checksums.sh some-table.txt out.txt
#
# `RECORD_CHECKSUMS=1 ./scripts/run.sh` does the same thing from a run that is
# in memory; this script is for recording from a collection that finished.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

table=${1:-results/table.txt}
out=${2:-results/checksums.txt}

if [ ! -f "$table" ]; then
  echo "error: no $table" >&2
  exit 2
fi
rows=$(($(wc -l <"$table") - 1))
[ "$rows" -gt 0 ] || { echo "error: $table has no rows" >&2; exit 2; }

{
  echo "# framework|scenario|checksum -- recorded from $table at $(date -Iseconds)."
  echo "# Re-record only from a table you trust: this is what future runs are compared against."
  awk -F'|' 'NR > 1 && $6 ~ /^[0-9]/ { print $1 "|" $2 "|" $6 }' "$table" | sort
} >"$out.tmp"

n=$(grep -cv '^#' "$out.tmp")
mv "$out.tmp" "$out"
echo "recorded $n checksums from $rows rows of $table into $out"
