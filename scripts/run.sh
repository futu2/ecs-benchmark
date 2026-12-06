#!/usr/bin/env bash
# Run every scenario, every implementation, and write one table.
#
#   ./scripts/run.sh                 # everything
#   ./scripts/run.sh rust            # Rust frameworks only
#   ./scripts/run.sh hs              # olmecs only
#   ./scripts/run.sh apecs           # apecs only
#   RUNS=5 CPU=6 ./scripts/run.sh    # override repeats / core
#
# A partial run merges into results/table.txt: rows for the frameworks it did
# not run are kept. A full run rewrites the table.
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

export DOTNET_CLI_HOME=${DOTNET_CLI_HOME:-$root/.dotnet}
export NUGET_PACKAGES=${NUGET_PACKAGES:-$root/.nuget}

which_side=${1:-all}
CPU=${CPU:-6}
RUNS=${RUNS:-5}
OUT=${OUT:-results/table.txt}
NEW_OUT="$OUT.new"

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
APECS_BIN=hs/build-apecs
CS_BIN=cs/FennecsBench/bin/Release/net10.0/ecs-benchmark-fennecs.dll
CPP_BIN=cpp/EnttBench/build/entt-benchmark

rust_frameworks="baseline hecs bevy shipyard specs legion flecs"
cs_scenarios="sparse-1 sparse-10 sparse-50 sparse-90 sparse-100 shapes-f32x2 shapes-f32x4 shapes-f32x8 three-components multi-query structural spawn bulk-spawn random-write fragmentation random-access lifecycle many-archetypes scale-1000 scale-10000 scale-100000 scale-1000000"
scenarios="sparse-1 sparse-10 sparse-50 sparse-90 sparse-100 shapes-f32x2 shapes-f32x4 shapes-f32x8 three-components multi-query structural spawn bulk-spawn random-write fragmentation random-access lifecycle many-archetypes scale-1000 scale-10000 scale-100000 scale-1000000 scale-4000000 scale-16000000 scale-32000000 scale-64000000"

{
  echo "framework|scenario|build_ns|update_ns|ns_per_visited|checksum"
} > "$NEW_OUT"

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
        echo "$line" >> "$NEW_OUT"
        printf '  %-22s %-18s %s\n' "$fw" "$sc" "$(echo "$line" | cut -d'|' -f5)"
      done
    done
  fi
fi

# ---------------------------------------------------------------------------
# The Haskell benchmarks print a human-readable report, not one line per
# scenario, and several of them cover a whole family in one run (SparseBench
# prints sparse-1 through sparse-100). So they are run once per binary and
# parsed into the same six columns the Rust side emits.
#
# Parsing rather than adding a --machine flag to six programs: one place to
# change when a report is reworded, and the humans keep the readable output.
# The apecs drivers print the same report, so the same parser serves both.
parse_hs() {
  local fw=$1
  awk -v fw="$fw" '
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
    # three-components  0.765 ns/visited  (hits=1000, checksum=...)
    /^  three-components +[0-9.]+ ns\/visited/ {
      name = $1
      t = $2
      ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
      printf "%s|%s|0|0|%s|%s\n", fw, name, t, ck
      next
    }
    # multi-query  0.54 ns/visited  (visits=40000, checksum=...)
    /^  multi-query +[0-9.]+ ns\/visited/ {
      name = $1
      t = $2
      ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
      printf "%s|%s|0|0|%s|%s\n", fw, name, t, ck
      next
    }
    # structural  49.6 ns/entity/cycle  (hits=1000, checksum=1000)
    /^  structural +[0-9.]+ ns\/entity\/cycle/ {
      name = $1
      t = $2
      ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
      printf "%s|%s|0|0|%s|%s\n", fw, name, t, ck
      next
    }
    # spawn  33.1 ns/entity  (hits=10000, checksum=10000)
    #
    # spawn and bulk-spawn are build-only: the build is the operation under
    # test, so it is reported in the update column like `lifecycle`. The
    # Haskell side prints n/a for bulk-spawn, because neither olmecs nor apecs
    # has a batch spawn API above the per-entity constructor.
    /^  spawn +[0-9.]+ ns\/entity/ {
      ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
      printf "%s|spawn|0|0|%s|%s\n", fw, $2, ck
      next
    }
    /^  bulk-spawn n\/a/ {
      printf "%s|bulk-spawn|n/a|n/a|n/a|n/a\n", fw
      next
    }
    # random-write  21.6 ns/lookup  (checksum=...)
    /^  random-write +[0-9.]+ ns\/lookup/ {
      ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
      printf "%s|random-write|0|0|%s|%s\n", fw, $2, ck
      next
    }
    # fragmentation  9.1 ns/entity  (hits=5000, checksum=...)
    /^  fragmentation +[0-9.]+ ns\/entity/ {
      ck = $0; sub(/.*checksum=/, "", ck); sub(/\).*/, "", ck)
      printf "%s|fragmentation|0|0|%s|%s\n", fw, $2, ck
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
    # cmapV laneAdd ...  0.187 ns/visited  -- the old many-archetypes
    # number, measured on a store-level kernel. WorldBench now uses the
    # game API and labels the operation it ran; match that label.
    /^  cmap one component / {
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
    END {
      if (many != "") {
        ck = (ck_many == "" ? "n/a" : ck_many)
        printf "%s|many-archetypes|0|0|%s|%s\n", fw, many, ck
      }
    }
  '
}

# Run one family of Haskell drivers and append the parsed rows to $NEW_OUT.
#   run_hs_group <framework label> <binary dir> <binary names...>
run_hs_group() {
  local label=$1 dir=$2
  shift 2
  if [ ! -d "$dir" ]; then
    echo "missing $dir -- run scripts/build.sh" >&2
    return
  fi
  local name best_out best_val out parsed s
  for name in "$@"; do
    [ -x "$dir/$name" ] || continue
    best_out=""
    best_val=999999
    for _ in $(seq "$RUNS"); do
      out=$(taskset -c "$CPU" "$dir/$name" 2>/dev/null) || continue
      [ -z "$out" ] && continue
      parsed=$(printf '%s\n' "$out" | parse_hs "$label")
      [ -z "$parsed" ] && continue
      # rank by the sum of the times in this report, so the retained run is
      # a consistently fast one rather than a mix of rows from different runs
      s=$(printf '%s\n' "$parsed" | awk -F'|' '{t+=$5} END{printf "%.6f", t}')
      if awk -v a="$s" -v b="$best_val" 'BEGIN{exit !(a<b)}'; then
        best_val="$s"; best_out="$parsed"
      fi
    done
    if [ -n "$best_out" ]; then
      printf '%s\n' "$best_out" >> "$NEW_OUT"
      printf '%s\n' "$best_out" | sed 's/^/  /'
    fi
  done
}

if [ "$which_side" = "all" ] || [ "$which_side" = "hs" ]; then
  echo "== olmecs =="
  run_hs_group "olmecs" "$HS_BIN" \
    SparseBench ShapesBench ThreeBench MultiBench StructuralBench SpawnBench RandomWriteBench FragmentationBench WorldBench RandomBench LifecycleBench ScaleBench
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "apecs" ]; then
  echo "== apecs =="
  run_hs_group "apecs 0.10.1" "$APECS_BIN" \
    SparseBench ShapesBench ThreeBench MultiBench StructuralBench SpawnBench RandomWriteBench FragmentationBench WorldBench RandomBench LifecycleBench ScaleBench
  # apecs' Map store stops at 1 M entities (see hs/apecs/ScaleBench.hs), so the
  # larger scale points are honestly absent rather than measured in a different
  # configuration. Fill them in as n/a -- but only if the drivers actually ran,
  # so a missing build does not masquerade as eight measured absences.
  if [ -d "$APECS_BIN" ]; then
    for sc in $scenarios; do
      grep -q "^apecs 0.10.1|$sc|" "$NEW_OUT" \
        || echo "apecs 0.10.1|$sc|n/a|n/a|n/a|n/a" >> "$NEW_OUT"
    done
  fi
fi


if [ "$which_side" = "all" ] || [ "$which_side" = "cpp" ]; then
  echo "== EnTT =="
  if [ -x "$CPP_BIN" ]; then
    for sc in $scenarios; do
      line=$(best_of "$CPP_BIN" "$sc")
      case "$line" in \|n/a*) line="EnTT 4.0|$sc|n/a|n/a|n/a|n/a" ;; esac
      echo "$line" >> "$NEW_OUT"
      printf "  %-22s %s\n" "$sc" "$(echo "$line" | cut -d"|" -f5)"
    done
  else
    echo "missing $CPP_BIN -- run scripts/build.sh cpp" >&2
  fi
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "cs" ]; then
  echo "== fennecs =="
  if [ -f "$CS_BIN" ]; then
    for sc in $cs_scenarios; do
      line=$(best_of dotnet "$CS_BIN" "$sc")
      case "$line" in \|n/a*) line="fennecs 0.7.3|$sc|n/a|n/a|n/a|n/a" ;; esac
      echo "$line" >> "$NEW_OUT"
      printf "  %-22s %s\n" "$sc" "$(echo "$line" | cut -d"|" -f5)"
    done
    # fennecs is capped at 1 M in the driver: its per-entity spawn path costs
    # ~1 us, so 4 M+ is hours and GBs; report the honest n/a instead.
    for sc in $scenarios; do
      grep -q "^fennecs 0.7.3|$sc|" "$NEW_OUT" \
        || echo "fennecs 0.7.3|$sc|n/a|n/a|n/a|n/a" >> "$NEW_OUT"
    done
  else
    echo "missing $CS_BIN -- run scripts/build.sh cs" >&2
  fi
fi

# Merge a partial run into the existing table, keyed by framework|scenario, so
# running one side does not discard the rows measured by another. A full run
# (side=all) replaces the file.
if [ "$which_side" = "all" ] || [ ! -s "$OUT" ]; then
  mv "$NEW_OUT" "$OUT"
else
  awk -F'|' '
    NR==FNR {
      if (FNR == 1) next
      key = $1 "|" $2
      row[key] = $0
      order[++n] = key
      next
    }
    {
      if (FNR == 1) { print; next }
      key = $1 "|" $2
      if (key in row) { print row[key]; delete row[key] } else print
    }
    END {
      for (i = 1; i <= n; i++) {
        key = order[i]
        if (key in row) print row[key]
      }
    }
  ' "$NEW_OUT" "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
  rm -f "$NEW_OUT"
fi

echo
echo "wrote $OUT"
echo "load at end: $(cut -d' ' -f1 /proc/loadavg)"
echo
echo "NOTE: compare only rows taken at similar load. Above ~1.5 the numbers move"
echo "      by tens of percent and the ordering can invert."
