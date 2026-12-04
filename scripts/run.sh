#!/usr/bin/env bash
# Run every scenario, every implementation, and write one table.
#
#   ./scripts/run.sh                 # everything
#   ./scripts/run.sh rust            # Rust frameworks only
#   ./scripts/run.sh hs              # dynamecs only
#   RUNS=5 CPU=6 ./scripts/run.sh    # override repeats / core
#
# Measurement protocol, each point of which cost real debugging to find:
#
#   1. One scenario per process. A binary carrying several measures ~1.8x
#      slower than the same scenario alone.
#   2. CPU pinned with taskset. Unpinned the same binary varies up to 4x.
#   3. Best of N, not mean. Outliers are the norm on a shared machine.
#   4. The checksum is printed and checked. A loop whose result is discarded is
#      deleted by the optimiser, and then all you are timing is the harness.
#   5. Machine load is recorded. Above ~1.5 the numbers are not comparable.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

which_side=${1:-all}
CPU=${CPU:-6}
RUNS=${RUNS:-5}
OUT=${OUT:-results/table.txt}

mkdir -p results

load=$(cut -d' ' -f1 /proc/loadavg)
echo "load at start: $load"

# Collects `best of RUNS` for one command, prints the winning line.
best_of() {
  local best="" t bestt=""
  for _ in $(seq "$RUNS"); do
    out=$(taskset -c "$CPU" "$@" 2>/dev/null) || continue
    [ -z "$out" ] && continue
    t=$(echo "$out" | cut -d'|' -f5)
    if [ -z "$bestt" ] || awk -v a="$t" -v b="$bestt" 'BEGIN{exit !(a<b)}'; then
      bestt="$t"; best="$out"
    fi
  done
  # Always six fields, even for an unimplemented scenario, so the output is a
  # table rather than a table with holes in it.
  if [ -z "$best" ]; then echo "|n/a|n/a|n/a|n/a"; else echo "$best"; fi
}

RUST_BIN=rust/target/release/ecs-benchmark
HS_BIN=hs/build

rust_frameworks="baseline hecs bevy shipyard specs legion flecs"
scenarios="sparse-1 sparse-10 sparse-50 sparse-90 sparse-100 shapes-f32x2 shapes-f32x4 shapes-f32x8 random-access lifecycle many-archetypes scale-1000 scale-10000 scale-100000 scale-1000000 scale-4000000 scale-16000000 scale-32000000 scale-64000000"
# `parallel` is a pseudo-framework on the Rust side: `ecs-benchmark parallel
# bevy` rather than `ecs-benchmark bevy parallel`. Listed separately so the
# scenario loop stays uniform.
parallel_frameworks="baseline bevy shipyard"

{
  echo "framework|scenario|build_ns|update_ns|ns_per_visited|checksum"
} > "$OUT"

if [ "$which_side" = "all" ] || [ "$which_side" = "rust" ]; then
  if [ ! -x "$RUST_BIN" ]; then
    echo "missing $RUST_BIN -- run scripts/build.sh rust" >&2
  else
    # The `n/a` rows are built here rather than by the binary, so they need the
    # same framework label the binary would have printed. Without this the table
    # carries both `specs 0.20` and `specs`, and the same for flecs.
    label_for() {
      case "$1" in
        baseline) echo "rust baseline" ;;
        hecs)     echo "hecs 0.11" ;;
        bevy)     echo "bevy_ecs 0.20" ;;
        shipyard) echo "shipyard 0.11" ;;
        specs)    echo "specs 0.20" ;;
        legion)   echo "legion 0.4" ;;
        flecs)    echo "flecs 0.1" ;;
        *)        echo "$1" ;;
      esac
    }
    for fw in $rust_frameworks; do
      for sc in $scenarios; do
        line=$(best_of "$RUST_BIN" "$fw" "$sc")
        # best_of returns an empty tail for an unimplemented pair; build a
        # complete row here, where the framework and scenario names are known.
        case "$line" in
          \|n/a*) line="$(label_for "$fw")|$sc|n/a|n/a|n/a|n/a" ;;
        esac
        echo "$line" >> "$OUT"
        printf '  %-22s %-18s %s\n' "$fw" "$sc" "$(echo "$line" | cut -d'|' -f5)"
      done
    done
    # Rust parallel scenarios: one row per framework that ships a parallel API.
    for fw in $parallel_frameworks; do
      line=$(best_of "$RUST_BIN" parallel "$fw")
      case "$line" in
        \|n/a*) line="$(label_for "$fw") (par)|parallel-100|n/a|n/a|n/a|n/a" ;;
      esac
      echo "$line" >> "$OUT"
      printf '  %-22s %-18s %s\n' "$fw (par)" "parallel-100" "$(echo "$line" | cut -d'|' -f5)"
    done
  fi
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "hs" ]; then
  if [ ! -d "$HS_BIN" ]; then
    echo "missing $HS_BIN -- run scripts/build.sh hs" >&2
  else
    # The Haskell benchmarks print a human-readable report, not one line per
    # scenario, and several of them cover a whole family in one run (SparseBench
    # prints sparse-1 through sparse-100). So they are run once and their output
    # is parsed into the same six columns the Rust side emits.
    #
    # Parsing rather than adding a --machine flag to six programs: one place to
    # change when a report is reworded, and the humans keep the readable output.
    parse_hs() {
      local bin=$1
      awk -v fw="dynamecs" '
        # ---- checksums that live on their own line, before the timing line.
        # RandomBench: "  checksum 4999950000 (expect 4999950000)"
        /^  checksum [0-9]+/ { ck_rand = $2; next }
        # WorldBench:  "  checksum: pos[0] = 2002.0"
        /^  checksum: pos\[0\] = / { ck_many = $NF; next }
        # ShapesBench: "  f32x2    after 1 join: ... ; after 2000: 2000"
        #   the read-back value is the last field; it validates the shape run.
        /^  f32x[0-9]+ +after 1 join:/ { ck_shape = $NF; next }

        # sparse-N  0.374 ns/visited  (hits=1000, checksum=11)
        /^  sparse-[0-9]+ +[0-9.]+ ns\/visited/ {
          name = $1
          t = $2
          ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
          printf "%s|%s|0|0|%s|%s\n", fw, name, t, ck
          next
        }
        # f32xN     0.127 ns/visited   -- checksum comes from the read-back line
        /^  f32x[0-9]+ +[0-9.]+ ns\/visited/ {
          ck = (ck_shape == "" ? "n/a" : ck_shape)
          printf "%s|shapes-%s|0|0|%s|%s\n", fw, $1, $2, ck
          next
        }
        # getC via runSystem   5.595 ns/lookup
        #
        # The label was "getComponent" when this benchmark called the store
        # directly. It now goes through the world/System interface, because the
        # raw-store number was not comparable to the reference rows: it skipped
        # the world, the system monad and the entity handle.
        /^  getC via runSystem +[0-9.]+ ns\/lookup/ {
          ck = (ck_rand == "" ? "n/a" : ck_rand)
          for (i = 2; i <= NF; i++) if ($i == "ns/lookup") val = $(i - 1)
          printf "%s|random-access|0|0|%s|%s\n", fw, val, ck
          next
        }
        # lifecycle:   8.20 ns/entity/cycle  (ck=9500)
        /^  lifecycle: +[0-9.]+ ns\/entity\/cycle/ {
          ck = $0; sub(/.*ck=/, "", ck); sub(/\).*/, "", ck)
          printf "%s|lifecycle|0|0|%s|%s\n", fw, $2, ck
          next
        }
        # The "random-access-batch" and "lifecycle-batch" rows are gone: both
        # were measured through the raw store API (getManyInto on bare unboxed
        # vectors, insertMany on a bare SparseSet), which is the layer the user
        # does not write against and which cannot be expressed once components
        # are Generic. The per-entity rows above are the comparable ones.
        #
        # cmapV laneAdd ...  0.187 ns/visited  -- the many-archetypes number.
        # Emitted in END, because WorldBench prints its checksum line *after*
        # this one; emitting here would always report n/a.
        #
        # The label used to be required as "cmapV laneAdd (addps)". That suffix
        # was wrong (this path pairs by entity, so no addps is emitted) and the
        # benchmark no longer prints it, so the match is on the prefix and the
        # value is taken as the field before "ns/visited" -- rewording the label
        # must not silently drop a table row.
        /^  cmapV laneAdd/ {
          for (i = 2; i <= NF; i++) if ($i == "ns/visited") many = $(i - 1)
          next
        }
        #   1000              0.130       2000   -- ScaleBench, entities ns/entity reps
        # ScaleBench prints no checksum: it asserts on a warm-up join instead
        # ("first position = 1.0" and a non-zero-lane check), so the honest
        # marker here is `warmup` rather than a fabricated 0.
        /^  [0-9]+ +[0-9.]+ +[0-9]+$/ {
          printf "%s|scale-%s|0|0|%s|warmup\n", fw, $1, $2
          next
        }
        #   8                 0.113      1.76x  -- ParallelBench, chunks ns/entity speedup
        /^  [0-9]+ +[0-9.]+ +[0-9.]+x$/ {
          printf "%s|parallel-%s|0|0|%s|warmup\n", fw, $1, $2
          next
        }
        END {
          if (many != "") {
            ck = (ck_many == "" ? "n/a" : ck_many)
            printf "%s|many-archetypes|0|0|%s|%s\n", fw, many, ck
          }
        }
      '
    }

    # ParallelBench gets its own invocation: it needs `+RTS -N` to have more
    # than one capability, and it must be pinned to a *range* of cores rather
    # than one, or the extra capabilities have nowhere to run. Every other
    # benchmark stays on the single pinned core.
    if [ -x "$HS_BIN/ParallelBench" ]; then
      par_cpus=${PAR_CPUS:-0-11}
      par_n=${PAR_N:-12}
      best_out=""
      best_val=999999
      for _ in $(seq "$RUNS"); do
        out=$(taskset -c "$par_cpus" "$HS_BIN/ParallelBench" +RTS -N"$par_n" -RTS 2>/dev/null) || continue
        [ -z "$out" ] && continue
        parsed=$(printf '%s\n' "$out" | parse_hs "$HS_BIN/ParallelBench")
        [ -z "$parsed" ] && continue
        s=$(printf '%s\n' "$parsed" | awk -F'|' '{t+=$5} END{printf "%.6f", t}')
        if awk -v a="$s" -v b="$best_val" 'BEGIN{exit !(a<b)}'; then
          best_val="$s"; best_out="$parsed"
        fi
      done
      if [ -n "$best_out" ]; then
        printf '%s\n' "$best_out" >> "$OUT"
        printf '%s\n' "$best_out" | sed 's/^/  /'
      fi
    fi

    for name in SparseBench ShapesBench WorldBench RandomBench LifecycleBench ScaleBench; do
      if [ -x "$HS_BIN/$name" ]; then
        best_out=""
        best_val=999999
        for _ in $(seq "$RUNS"); do
          out=$(taskset -c "$CPU" "$HS_BIN/$name" 2>/dev/null) || continue
          [ -z "$out" ] && continue
          parsed=$(printf '%s\n' "$out" | parse_hs "$HS_BIN/$name")
          [ -z "$parsed" ] && continue
          # rank by the sum of the times in this report, so the retained run is
          # a consistently fast one rather than a mix of rows from different runs
          s=$(printf '%s\n' "$parsed" | awk -F'|' '{t+=$5} END{printf "%.6f", t}')
          if awk -v a="$s" -v b="$best_val" 'BEGIN{exit !(a<b)}'; then
            best_val="$s"; best_out="$parsed"
          fi
        done
        if [ -n "$best_out" ]; then
          printf '%s\n' "$best_out" >> "$OUT"
          printf '%s\n' "$best_out" | sed 's/^/  /'
        fi
      fi
    done
  fi
fi

echo
echo "wrote $OUT"
echo "load at end: $(cut -d' ' -f1 /proc/loadavg)"
echo
echo "NOTE: compare only rows taken at similar load. Above ~1.5 the numbers move"
echo "      by tens of percent and the ordering can invert."
