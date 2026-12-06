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
#
# Like run.sh, the result file is only replaced after every expected row exists;
# a crashed or half-built run leaves the previous table alone and exits non-zero.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

export LC_ALL=C

CPU=${CPU:-0-7}
RUNS=${RUNS:-5}
OUT=${OUT:-results/parallel.txt}
NEW_OUT="$OUT.new"
ERRLOG=results/errors.log
PROV=results/runs.log
PARTIAL=${ALLOW_PARTIAL:-0}

mkdir -p "$(dirname "$OUT")" results

die() {
  echo "error: $*" >&2
  exit 2
}
fail() {
  echo "error: $*" >&2
  echo "       $OUT was not modified." >&2
  rm -f "$NEW_OUT"
  exit 2
}

command -v taskset >/dev/null 2>&1 || die "taskset not found (util-linux)"
taskset -c "$CPU" true 2>/dev/null || die "cannot pin to CPU '$CPU' on this machine (nproc=$(nproc))"
case "$RUNS" in
  *[!0-9]* | '') die "RUNS must be a positive integer, got '$RUNS'" ;;
esac
[ "$RUNS" -ge 1 ] || die "RUNS must be >= 1"

RUST_BIN=rust/target/release/ecs-benchmark-par
HS_BIN=hs/build/ParallelBench

rust_par="baseline bevy shipyard specs legion"
sizes=${1:-"100000 1000000 4000000"}

load=$(cut -d' ' -f1 /proc/loadavg)
echo "load at start: $load"
rustc_ver=$(rustc --version 2>/dev/null | awk '{print $2}')
ghc_ver=$(ghc --version 2>/dev/null | awk '{print $NF}')

BEST_CAUSE=""
# Best of RUNS process runs, ranked by the parallel-pass time in column 5
# (minimum wins, like the single-core table). Returns non-zero and sets
# BEST_CAUSE when no run produced a row.
best_par() {
  local best="" bestt="" rc out t
  BEST_CAUSE="crash"
  for _ in $(seq "$RUNS"); do
    out=$(taskset -c "$CPU" "$@" 2>>"$ERRLOG")
    rc=$?
    if [ -z "$out" ]; then
      if [ "$rc" -eq 0 ]; then BEST_CAUSE="no-output"; else BEST_CAUSE="crash(rc=$rc)"; fi
      continue
    fi
    t=$(printf '%s\n' "$out" | head -n 1 | cut -d'|' -f5)
    if [ -z "$bestt" ] || awk -v a="$t" -v b="$bestt" 'BEGIN{exit !(a<b)}'; then
      bestt="$t"
      best="$out"
    fi
  done
  if [ -z "$best" ]; then echo "n/a:$BEST_CAUSE"; return 1; else printf '%s\n' "$best"; fi
}

ran=0

{
  echo "framework|threads|entities|serial_ns|parallel_ns|speedup|checksum"
} >"$NEW_OUT"

if [ ! -x "$RUST_BIN" ]; then
  if [ "$PARTIAL" = 1 ]; then
    echo "skipping rust: missing $RUST_BIN" >&2
  else
    fail "missing $RUST_BIN -- run scripts/build.sh rust"
  fi
else
  for fw in $rust_par; do
    for n in $sizes; do
      if line=$(best_par "$RUST_BIN" "$fw" "$n"); then
        echo "$line" >>"$NEW_OUT"
      else
        echo "$fw|n/a|$n|n/a|n/a|n/a|n/a:${line#n/a:}" >>"$NEW_OUT"
      fi
      printf '  %-22s %-10s %s\n' "$fw" "$n" "$(tail -n 1 "$NEW_OUT" | cut -d'|' -f6)"
    done
  done
  ran=1
fi

if [ ! -x "$HS_BIN" ]; then
  if [ "$PARTIAL" = 1 ]; then
    echo "skipping olmecs: missing $HS_BIN" >&2
  else
    fail "missing $HS_BIN -- run scripts/build.sh hs"
  fi
else
  for n in $sizes; do
    if line=$(best_par "$HS_BIN" "$n" +RTS -N8 -RTS); then
      echo "$line" >>"$NEW_OUT"
    else
      echo "olmecs|n/a|$n|n/a|n/a|n/a|n/a:${line#n/a:}" >>"$NEW_OUT"
    fi
    printf '  %-22s %-10s %s\n' "olmecs" "$n" "$(tail -n 1 "$NEW_OUT" | cut -d'|' -f6)"
  done
  ran=1
fi

[ "$ran" = 1 ] || fail "nothing ran; check the build"

# Every (framework, entities) pair the sides above claim must be present exactly
# once. A crash is a row with an n/a cause; a missing row is a failure.
expected=0
for _ in $rust_par; do
  for _ in $sizes; do expected=$((expected + 1)); done
done
for _ in $sizes; do expected=$((expected + 1)); done

rows=$(( $(wc -l <"$NEW_OUT") - 1 ))
[ "$rows" -eq "$expected" ] || fail "expected $expected rows, got $rows"

dups=$(cut -d'|' -f1,3 "$NEW_OUT" | sort | uniq -d)
[ -z "$dups" ] || fail "duplicate rows: $(echo "$dups" | tr '\n' ' ')"

mv "$NEW_OUT" "$OUT"

{
  printf '%s side=parallel cpu=%s runs=%s rows=%s load0=%s load1=%s commit=%s olmecs=%s rustc=%s ghc=%s\n' \
    "$(date -Iseconds)" "$CPU" "$RUNS" "$rows" "$load" "$(cut -d' ' -f1 /proc/loadavg)" \
    "$(git rev-parse --short HEAD 2>/dev/null || echo none)" \
    "$(git -C ../olmecs rev-parse --short HEAD 2>/dev/null || echo none)" \
    "${rustc_ver:-none}" "${ghc_ver:-none}"
} >>"$PROV"

echo
echo "wrote $OUT ($rows rows)"
echo "provenance appended to $PROV"
echo "load at end: $(cut -d' ' -f1 /proc/loadavg)"
echo
echo "NOTE: this table is a different protocol from results/table.txt;"
echo "      compare speedups, not parallel_ns across frameworks."