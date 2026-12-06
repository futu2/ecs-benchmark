#!/usr/bin/env bash
# Run the parallel iteration benchmark and write results/parallel.txt.
#
#   ./scripts/run-parallel.sh              # all supported frameworks, 100K-4M
#   ./scripts/run-parallel.sh 1000000      # one entity count
#   CPU=0-7 RUNS=5 ./scripts/run-parallel.sh
#
# This is a separate measurement protocol from `scripts/run.sh`: the process is
# pinned to 8 cores and every framework is allowed its own worker pool. Serial
# and parallel passes are measured in the same process on the same world, so the
# reported speedup is intra-process. Rows are not merged into table.txt.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

CPU=${CPU:-0-7}
RUNS=${RUNS:-5}
OUT=${OUT:-results/parallel.txt}
NEW_OUT="$OUT.new"

RUST_BIN=rust/target/release/ecs-benchmark-par
HS_BIN=hs/build/ParallelBench

rust_par="baseline bevy shipyard specs legion"
sizes=${1:-"100000 1000000 4000000"}

load=$(cut -d' ' -f1 /proc/loadavg)
echo "load at start: $load"

# Collects the best of RUNS process runs for one command, ranked by the
# parallel-pass time in column 5 (minimum wins, like the single-core table).
best_par() {
  local best="" bestt=""
  for _ in $(seq "$RUNS"); do
    out=$(taskset -c "$CPU" "$@" 2>/dev/null) || continue
    [ -z "$out" ] && continue
    local t
    t=$(echo "$out" | cut -d'|' -f5)
    if [ -z "$bestt" ] || awk -v a="$t" -v b="$bestt" 'BEGIN{exit !(a<b)}'; then
      bestt="$t"
      best="$out"
    fi
  done
  if [ -z "$best" ]; then echo "n/a|n/a"; else echo "$best"; fi
}

{
  echo "framework|threads|entities|serial_ns|parallel_ns|speedup|checksum"
} > "$NEW_OUT"

if [ ! -x "$RUST_BIN" ]; then
  echo "missing $RUST_BIN -- run scripts/build.sh rust" >&2
else
  for fw in $rust_par; do
    for n in $sizes; do
      line=$(best_par "$RUST_BIN" "$fw" "$n")
      echo "$line" >> "$NEW_OUT"
      printf '  %-22s %-10s %s\n' "$fw" "$n" "$(echo "$line" | cut -d'|' -f6)"
    done
  done
fi

if [ ! -x "$HS_BIN" ]; then
  echo "missing $HS_BIN -- run scripts/build.sh hs" >&2
else
  for n in $sizes; do
    line=$(best_par "$HS_BIN" "$n" +RTS -N8 -RTS)
    echo "$line" >> "$NEW_OUT"
    printf '  %-22s %-10s %s\n' "olmecs" "$n" "$(echo "$line" | cut -d'|' -f6)"
  done
fi

mv "$NEW_OUT" "$OUT"
echo
echo "wrote $OUT"
echo "load at end: $(cut -d' ' -f1 /proc/loadavg)"
echo
echo "NOTE: this table is a different protocol from results/table.txt;"
echo "      compare speedups, not parallel_ns across frameworks."