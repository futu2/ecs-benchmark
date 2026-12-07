#!/usr/bin/env bash
# Run every scenario, every implementation, and write one table.
#
#   ./scripts/run.sh                 # everything
#   ./scripts/run.sh rust            # Rust frameworks only
#   ./scripts/run.sh hs              # olmecs only
#   ./scripts/run.sh apecs           # apecs only
#   ALLOW_PARTIAL=1 ./scripts/run.sh # skip sides whose binary is missing
#   RECORD_CHECKSUMS=1 ./scripts/run.sh   # re-record results/checksums.txt
#   RUNS=5 CPU=6 ./scripts/run.sh    # override repeats / core
#
# A partial run merges into results/table.txt: rows for the frameworks it did
# not run are kept. A full run rewrites the table -- but only after every
# expected row exists and every recorded checksum matches. A run that loses its
# binaries, crashes a scenario, or changes a checksum leaves the table alone and
# exits non-zero; it never writes a header-only or half-measured table over one
# that was measured.
#
# Measurement protocol, each point of which cost real debugging to find:
#
#   1. One scenario per process. A binary carrying several measures ~1.8x
#      slower than the same scenario alone.
#   2. CPU pinned with taskset. Unpinned the same binary varies up to 4x.
#   3. Best of N, not mean. Outliers are the norm on a shared machine.
#   4. The checksum is printed, compared against results/checksums.txt, and a
#      mismatch fails the run. A loop whose result is discarded is deleted by
#      the optimiser, and then all you are timing is the harness.
#   5. Machine load is recorded, in results/runs.log next to the commit and the
#      toolchain versions. Above ~1.5 the numbers are not comparable.
#
# `n/a` cells carry their cause in the checksum column, because "not
# implemented", "crashed" and "not measured here" are different facts:
#
#   n/a:api            the library cannot express the scenario
#   n/a:config         measured with a configuration this suite does not run
#   n/a:not-measured   expressible, deliberately not run (size/time cap)
#   n/a:crash          the binary exited non-zero (see results/errors.log)
#   n/a:no-output      the binary exited 0 but printed no row
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

export DOTNET_CLI_HOME=${DOTNET_CLI_HOME:-$root/.dotnet}
export NUGET_PACKAGES=${NUGET_PACKAGES:-$root/.nuget}
# Numeric parsing, `printf` decimals and `cut` must not follow the user's locale.
export LC_ALL=C

which_side=${1:-all}
CPU=${CPU:-6}
RUNS=${RUNS:-5}
OUT=${OUT:-results/table.txt}
NEW_OUT="$OUT.new"
CHECKSUMS=${CHECKSUMS:-results/checksums.txt}
ERRLOG=results/errors.log
PROV=results/runs.log
PARTIAL=${ALLOW_PARTIAL:-0}
RECORD_CHECKSUMS=${RECORD_CHECKSUMS:-0}
TAGS=${TAGS:-}
ONLY=${ONLY:-}

mkdir -p "$(dirname "$OUT")" results

# Fail rather than emit a table of `n/a`: a CPU that taskset cannot bind used
# to turn every cell into n/a with exit code 0.
die() {
  echo "error: $*" >&2
  rm -f "$NEW_OUT"
  exit 2
}
command -v taskset >/dev/null 2>&1 || die "taskset not found (util-linux)"
taskset -c "$CPU" true 2>/dev/null || die "cannot pin to CPU '$CPU' on this machine (nproc=$(nproc))"
case "$RUNS" in
  *[!0-9]* | '') die "RUNS must be a positive integer, got '$RUNS'" ;;
esac
[ "$RUNS" -ge 1 ] || die "RUNS must be >= 1"

load=$(cut -d' ' -f1 /proc/loadavg)
echo "load at start: $load"

rustc_ver=$(rustc --version 2>/dev/null | awk '{print $2}')
ghc_ver=$(ghc --version 2>/dev/null | awk '{print $NF}')
gcc_ver=$(gcc -dumpfullversion 2>/dev/null)
dotnet_ver=$(dotnet --version 2>/dev/null)
rustc_ver=${rustc_ver:-none}
ghc_ver=${ghc_ver:-none}
gcc_ver=${gcc_ver:-none}
dotnet_ver=${dotnet_ver:-none}

RUST_BIN=rust/target/release/ecs-benchmark
HS_BIN=hs/build
APECS_BIN=hs/build-apecs
CS_BIN=cs/FennecsBench/bin/Release/net10.0/ecs-benchmark-fennecs.dll
CPP_BIN=cpp/EnttBench/build/entt-benchmark

# Scenario names, scale sizes and framework labels live in one place so this
# harness and run-memory.sh cannot disagree about them.
. "$root/scripts/lib.sh"

# Selection: TAGS=scale, ONLY="sparse-10 spawn". Unknown names and unknown tags
# are errors rather than an empty run that looks like a successful one.
if [ -n "$TAGS" ]; then
  known=$(all_scenario_tags | paste -sd' ' -)
  for t in $TAGS; do
    case " $known " in
      *" $t "*) ;;
      *) die "unknown tag '$t'; known: $(echo $known)" ;;
    esac
  done
fi
if [ -n "$ONLY" ]; then
  for sc in $ONLY; do
    case " $scenarios " in
      *" $sc "*) ;;
      *) die "unknown scenario '$sc'" ;;
    esac
  done
fi
if [ -n "$TAGS$ONLY" ]; then
  scenarios=$(selected_scenarios | paste -sd' ' -)
  [ -n "$scenarios" ] || die "selection matched no scenario (TAGS='$TAGS' ONLY='$ONLY')"
  kept_cs=""
  for sc in $cs_scenarios; do
    case " $scenarios " in *" $sc "*) kept_cs="$kept_cs $sc" ;; esac
  done
  cs_scenarios=$kept_cs
  echo "selection: $(echo $scenarios | wc -w) scenarios ($(echo $scenarios))"
fi

# Scenarios these sides legitimately do not measure. Filled with a cause rather
# than left missing, so a parse failure is still a failure.
apecs_na="structural bulk-spawn scale-4000000 scale-16000000 scale-32000000 scale-64000000"
cs_na="scale-4000000 scale-16000000 scale-32000000 scale-64000000"

na_cause() {
  local label=$1 sc=$2
  case "$label" in
    "apecs 0.10.1")
      case "$sc" in
        structural | bulk-spawn) echo "api" ;;
        scale-*) echo "config" ;;
        *) echo "api" ;;
      esac
      ;;
    "fennecs 0.7.3")
      case "$sc" in
        scale-*) echo "not-measured" ;;
        *) echo "api" ;;
      esac
      ;;
    *) echo "api" ;;
  esac
}

# The complete set of rows a side must produce, measured or n/a.
expected_keys() {
  local side=$1 fw sc
  case "$side" in
    rust)
      for fw in $rust_frameworks; do
        for sc in $scenarios; do echo "$(label_for "$fw")|$sc"; done
      done
      ;;
    hs)
      for sc in $scenarios; do echo "olmecs|$sc"; done
      ;;
    apecs)
      for sc in $scenarios; do echo "apecs 0.10.1|$sc"; done
      ;;
    cpp)
      for sc in $scenarios; do echo "EnTT 4.0|$sc"; done
      ;;
    cs)
      for sc in $scenarios; do echo "fennecs 0.7.3|$sc"; done
      ;;
  esac
}

# Abort without touching $OUT.
fail() {
  echo "error: $*" >&2
  echo "       $OUT was not modified." >&2
  rm -f "$NEW_OUT"
  exit 2
}

# Set by best_of when it has to emit an n/a tail.
BEST_CAUSE=""
# Collects `best of RUNS` for one command. On success the raw six-field row is
# printed. On failure the tail `|n/a|n/a|n/a|n/a:<cause>` is printed, so the
# caller can prefix the framework and scenario and still get six fields.
best_of() {
  local best="" bestt="" t rc out
  BEST_CAUSE="crash"
  for _ in $(seq "$RUNS"); do
    out=$(taskset -c "$CPU" "$@" 2>>"$ERRLOG")
    rc=$?
    if [ -z "$out" ]; then
      if [ "$rc" -eq 0 ]; then
        BEST_CAUSE="no-output"
      elif [ "$rc" -eq 3 ]; then
        BEST_CAUSE="api"
      else
        BEST_CAUSE="crash(rc=$rc)"
      fi
      continue
    fi
    t=$(printf '%s\n' "$out" | head -n 1 | cut -d'|' -f5)
    if [ -z "$bestt" ] || awk -v a="$t" -v b="$bestt" 'BEGIN{exit !(a<b)}'; then
      bestt="$t"
      best="$out"
    fi
  done
  if [ -z "$best" ]; then
    printf '|n/a|n/a|n/a|n/a:%s' "$BEST_CAUSE"
  else
    printf '%s' "$best"
  fi
}

has_failed_row() {
  case "$1" in \|n/a*) return 0 ;; (*) return 1 ;; esac
}

# ---------------------------------------------------------------------------
# The Haskell benchmarks print a human-readable report, not one line per
# scenario, and several cover a whole family in one run. They are parsed into
# the same six columns. Every timed row carries its build time, its total update
# time and its checksum on the same line, as
#
#   (hits=1000, build=12345, update=678, checksum=2002)
#
# so no rule can pick up a value left over from the previous row -- that is what
# produced the `[0,0]=1` cells, and the `0` build column, in the older table.
parse_hs() {
  local fw=$1
  awk -v fw="$fw" '
    # Value of KEY=<number> on this line, or "n/a".
    function val(key,    c, re) {
      c = $0
      re = key "=([0-9.]+)"
      if (match(c, re)) return substr(c, RSTART + length(key) + 1, RLENGTH - length(key) - 1)
      return "n/a"
    }
    function row(name, t, b, u, ck) {
      printf "%s|%s|%s|%s|%s|%s\n", fw, name, b, u, t, ck
    }

    # RandomBench prints the shared read-back on its own line, before the timing
    # lines: "  checksum 4999950000 (expect 4999950000)".
    /^  checksum [0-9]+/ { ck_rand = $2; next }
    # WorldBench: "  checksum: pos[0] = 2002.0".
    /^  checksum: pos\[0\] = / { ck_many = $NF; next }

    /^  sparse-[0-9]+ +[0-9.]+ ns\/visited/ { row($1, $2, val("build"), val("update"), val("checksum")); next }
    /^  three-components +[0-9.]+ ns\/visited/ { row($1, $2, val("build"), val("update"), val("checksum")); next }
    /^  multi-query +[0-9.]+ ns\/visited/ { row($1, $2, val("build"), val("update"), val("checksum")); next }
    /^  structural +[0-9.]+ ns\/entity\/cycle/ { row($1, $2, val("build"), val("update"), val("checksum")); next }
    /^  spawn +[0-9.]+ ns\/entity/ { row("spawn", $2, val("build"), val("update"), val("checksum")); next }
    /^  bulk-spawn +[0-9.]+ ns\/entity/ { row("bulk-spawn", $2, val("build"), val("update"), val("checksum")); next }
    /^  bulk-spawn n\/a/ { row("bulk-spawn", "n/a", "n/a", "n/a", "n/a:api"); next }
    /^  random-write +[0-9.]+ ns\/lookup/ { row("random-write", $2, val("build"), val("update"), val("checksum")); next }
    /^  fragmentation +[0-9.]+ ns\/entity/ { row("fragmentation", $2, val("build"), val("update"), val("checksum")); next }
    /^  f32x[0-9]+ +[0-9.]+ ns\/visited/ { row("shapes-" $1, $2, val("build"), val("update"), val("checksum")); next }

    # The random-access row is labelled with the operation it runs.
    /^  getC via runSystem +[0-9.]+ ns\/lookup/ {
      ck = (ck_rand == "" ? "n/a" : ck_rand)
      for (i = 2; i <= NF; i++) if ($i == "ns/lookup") val_ns = $(i - 1)
      row("random-access", val_ns, val("build"), val("update"), ck)
      next
    }
    /^  lifecycle: +[0-9.]+ ns\/entity\/cycle/ {
      c = $0; sub(/.*ck=/, "", c); sub(/\).*/, "", c)
      row("lifecycle", $2, val("build"), val("update"), c)
      next
    }

    # ScaleBench: "  1000  0.899  2000  (build=... update=... checksum=...)".
    /^  [0-9]+ +[0-9.]+ +[0-9]+ +\(build=/ {
      row("scale-" $1, $2, val("build"), val("update"), val("checksum"))
      next
    }

    # WorldBench labels the operation it ran; the row it feeds is many-archetypes.
    /^  cmap one component / {
      for (i = 2; i <= NF; i++) if ($i == "ns/visited") many = $(i - 1)
      many_bld = val("build"); many_upd = val("update")
      next
    }
    END {
      if (many != "") {
        ck = (ck_many == "" ? "n/a" : ck_many)
        row("many-archetypes", many, many_bld, many_upd, ck)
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
    if [ "$PARTIAL" = 1 ]; then
      echo "skipping $label: missing $dir" >&2
      return
    fi
    fail "missing $dir -- run scripts/build.sh"
  fi
  local name best_out best_val out parsed s rc wanted sc
  for name in "$@"; do
    if [ -n "$TAGS$ONLY" ]; then
      wanted=0
      for sc in $(hs_bench_scenarios "$name"); do
        case " $scenarios " in *" $sc "*) wanted=1 ;; esac
      done
      [ "$wanted" = 1 ] || continue
    fi
    # PARTIAL relaxes the whole-side check, not this one: a side whose directory
    # exists but whose drivers do not is not partly measured, it is unbuilt.
    if [ ! -x "$dir/$name" ]; then
      fail "missing $dir/$name -- run scripts/build.sh"
    fi
    best_out=""
    best_val=999999
    for _ in $(seq "$RUNS"); do
      # Parse stdout even on a non-zero exit: a driver that prints its rows and
      # then fails one argument has still measured those rows.
      out=$(taskset -c "$CPU" "$dir/$name" 2>>"$ERRLOG")
      rc=$?
      [ "$rc" -ne 0 ] && echo "# $name exited $rc" >>"$ERRLOG"
      [ -z "$out" ] && continue
      parsed=$(printf '%s\n' "$out" | parse_hs "$label")
      [ -z "$parsed" ] && continue
      if [ -n "$TAGS$ONLY" ]; then
        # These binaries always measure their whole family; a selection keeps
        # the rows it asked for and drops the rest.
        parsed=$(printf '%s\n' "$parsed" |
          awk -F'|' -v sel=" $scenarios " 'index(sel, " " $2 " ") { print }')
        [ -z "$parsed" ] && continue
      fi
      # Rank by the sum of the times in this report, so the retained run is a
      # consistently fast one rather than a mix of rows from different runs.
      # A run that lost a row to a parse failure now fails validation below
      # instead of winning this comparison.
      s=$(printf '%s\n' "$parsed" | awk -F'|' '{t+=$5} END{printf "%.6f", t}')
      if awk -v a="$s" -v b="$best_val" 'BEGIN{exit !(a<b)}'; then
        best_val="$s"
        best_out="$parsed"
      fi
    done
    if [ -n "$best_out" ]; then
      printf '%s\n' "$best_out" >>"$NEW_OUT"
      printf '%s\n' "$best_out" | sed 's/^/  /'
    fi
  done
}

# Record a row that a side legitimately does not measure.
na_row() {
  local label=$1 sc=$2
  printf '%s|%s|n/a|n/a|n/a|n/a:%s\n' "$label" "$sc" "$(na_cause "$label" "$sc")" >>"$NEW_OUT"
}

ran_sides=""

printf '\n# %s side=%s cpu=%s runs=%s\n' "$(date -Iseconds)" "$which_side" "$CPU" "$RUNS" >>"$ERRLOG"

{
  echo "framework|scenario|build_ns|update_ns|ns_per_visited|checksum"
} >"$NEW_OUT"

if [ "$which_side" = "all" ] || [ "$which_side" = "rust" ]; then
  if [ ! -x "$RUST_BIN" ]; then
    if [ "$PARTIAL" = 1 ]; then
      echo "skipping rust: missing $RUST_BIN" >&2
    else
      fail "missing $RUST_BIN -- run scripts/build.sh rust"
    fi
  else
    echo "== Rust =="
    for fw in $rust_frameworks; do
      for sc in $scenarios; do
        line=$(best_of "$RUST_BIN" "$fw" "$sc")
        if has_failed_row "$line"; then
          line="$(label_for "$fw")|$sc$line"
        fi
        echo "$line" >>"$NEW_OUT"
        printf '  %-22s %-18s %s\n' "$fw" "$sc" "$(echo "$line" | cut -d'|' -f5)"
      done
    done
    ran_sides="$ran_sides rust"
  fi
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "hs" ]; then
  echo "== olmecs =="
  if [ -d "$HS_BIN" ]; then
    run_hs_group "olmecs" "$HS_BIN" \
      SparseBench ShapesBench ThreeBench MultiBench StructuralBench SpawnBench \
      RandomWriteBench FragmentationBench WorldBench RandomBench LifecycleBench ScaleBench
    [ -d "$HS_BIN" ] && ran_sides="$ran_sides hs"
  else
    if [ "$PARTIAL" = 1 ]; then
      echo "skipping olmecs: missing $HS_BIN" >&2
    else
      fail "missing $HS_BIN -- run scripts/build.sh hs"
    fi
  fi
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "apecs" ]; then
  echo "== apecs =="
  if [ -d "$APECS_BIN" ]; then
    run_hs_group "apecs 0.10.1" "$APECS_BIN" \
      SparseBench ShapesBench ThreeBench MultiBench SpawnBench \
      RandomWriteBench FragmentationBench WorldBench RandomBench LifecycleBench ScaleBench
    for sc in $apecs_na; do
      grep -q "^apecs 0.10.1|$sc|" "$NEW_OUT" || na_row "apecs 0.10.1" "$sc"
    done
    ran_sides="$ran_sides apecs"
  else
    if [ "$PARTIAL" = 1 ]; then
      echo "skipping apecs: missing $APECS_BIN" >&2
    else
      fail "missing $APECS_BIN -- run scripts/build.sh apecs"
    fi
  fi
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "cpp" ]; then
  echo "== EnTT =="
  if [ -x "$CPP_BIN" ]; then
    for sc in $scenarios; do
      line=$(best_of "$CPP_BIN" "$sc")
      if has_failed_row "$line"; then
        line="EnTT 4.0|$sc$line"
      fi
      echo "$line" >>"$NEW_OUT"
      printf '  %-22s %s\n' "$sc" "$(echo "$line" | cut -d'|' -f5)"
    done
    ran_sides="$ran_sides cpp"
  else
    if [ "$PARTIAL" = 1 ]; then
      echo "skipping EnTT: missing $CPP_BIN" >&2
    else
      fail "missing $CPP_BIN -- run scripts/build.sh cpp"
    fi
  fi
fi

if [ "$which_side" = "all" ] || [ "$which_side" = "cs" ]; then
  echo "== fennecs =="
  if [ -f "$CS_BIN" ]; then
    for sc in $cs_scenarios; do
      line=$(best_of dotnet "$CS_BIN" "$sc")
      if has_failed_row "$line"; then
        line="fennecs 0.7.3|$sc$line"
      fi
      echo "$line" >>"$NEW_OUT"
      printf '  %-22s %s\n' "$sc" "$(echo "$line" | cut -d'|' -f5)"
    done
    for sc in $cs_na; do
      grep -q "^fennecs 0.7.3|$sc|" "$NEW_OUT" || na_row "fennecs 0.7.3" "$sc"
    done
    ran_sides="$ran_sides cs"
  else
    if [ "$PARTIAL" = 1 ]; then
      echo "skipping fennecs: missing $CS_BIN" >&2
    else
      fail "missing $CS_BIN -- run scripts/build.sh cs"
    fi
  fi
fi

[ -n "$ran_sides" ] || fail "nothing ran (side '$which_side'); check the build"

# ---------------------------------------------------------------------------
# Validate before anyone sees the table.
# ---------------------------------------------------------------------------

# Every expected key of every side that ran must be present, once.
for side in $ran_sides; do
  while IFS= read -r key; do
    grep -qF "$key|" "$NEW_OUT" || fail "missing row $key (a parse failure or a crashed run)"
  done < <(expected_keys "$side")
done

dups=$(cut -d'|' -f1,2 "$NEW_OUT" | sort | uniq -d)
[ -z "$dups" ] || fail "duplicate rows: $(echo "$dups" | tr '\n' ' ')"

rows=$(( $(wc -l <"$NEW_OUT") - 1 ))
replace=0
if [ "$which_side" = "all" ] && [ "$PARTIAL" = 0 ] && [ -z "$TAGS$ONLY" ]; then
  replace=1
fi

# The row count is derived from the expected keys, never hardcoded: adding a
# scenario must not silently change what a valid full run looks like.
expected_total=0
for side in $ran_sides; do
  n=$(expected_keys "$side" | wc -l)
  expected_total=$((expected_total + n))
done
[ "$rows" -eq "$expected_total" ] ||
  fail "expected $expected_total rows for sides [$ran_sides], got $rows"

# A checksum that changed means the driver, the harness knobs or the compiler
# changed. Either way the old table and the new run are not the same experiment,
# so the run stops. Recording is explicit: RECORD_CHECKSUMS=1.
if [ "$RECORD_CHECKSUMS" = 1 ]; then
  {
    echo "# framework|scenario|checksum -- recorded by scripts/run.sh at $(date -Iseconds)."
    echo "# Re-record only from a run you trust: this is what future runs are compared against."
    awk -F'|' 'NR > 1 && $6 ~ /^[0-9]/ { print $1 "|" $2 "|" $6 }' "$NEW_OUT"
    # Keep expectations for rows this run did not produce.
    [ -f "$CHECKSUMS" ] && awk -F'|' '$1 !~ /^#/ && NF == 3 { print }' "$CHECKSUMS"
  } | awk -F'|' '
      /^#/ { print; next }
      NF == 3 {
        key = $1 "|" $2
        if (!(key in seen)) { seen[key] = 1; store[key] = $0 }
      }
      END {
        for (k in store) print store[k]
      }
    ' | sort -u >"$CHECKSUMS.tmp" && mv "$CHECKSUMS.tmp" "$CHECKSUMS"
  echo "recorded checksums in $CHECKSUMS"
elif [ -f "$CHECKSUMS" ]; then
  if ! awk -F'|' '
      NR == FNR {
        if ($0 ~ /^#/ || NF < 3) next
        expected[$1 "|" $2] = $3
        next
      }
      $1 == "framework" { next }
      {
        key = $1 "|" $2
        if (!(key in expected)) next
        ck = $6
        if (ck ~ /^n\/a/) next
        if ((ck + 0) != (expected[key] + 0)) {
          printf "checksum mismatch %s: recorded %s, run produced %s\n", key, expected[key], ck > "/dev/stderr"
          bad = 1
        }
      }
      END { exit bad }
    ' "$CHECKSUMS" "$NEW_OUT"; then
    fail "checksums changed; re-measure deliberately and use RECORD_CHECKSUMS=1 (see $CHECKSUMS)"
  fi
fi

# ---------------------------------------------------------------------------
# Merge a partial run into the existing table, keyed by framework|scenario, so
# running one side does not discard the rows measured by another. A full run
# replaces the file.
if [ "$replace" = 1 ]; then
  mv "$NEW_OUT" "$OUT"
else
  awk -F'|' '
    NR == FNR {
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
  ' "$NEW_OUT" "$OUT" >"$OUT.tmp" && mv "$OUT.tmp" "$OUT" || fail "merge failed"
  rm -f "$NEW_OUT"
fi

{
  printf '%s side=%s sides="%s" cpu=%s runs=%s rows=%s selection="%s" load0=%s load1=%s commit=%s olmecs=%s rustc=%s ghc=%s gcc=%s dotnet=%s\n' \
    "$(date -Iseconds)" "$which_side" "$(echo "$ran_sides" | xargs)" "$CPU" "$RUNS" "$rows" \
    "$(echo "TAGS='$TAGS' ONLY='$ONLY'" | sed 's/ *$//')" \
    "$load" "$(cut -d' ' -f1 /proc/loadavg)" \
    "$(git rev-parse --short HEAD 2>/dev/null || echo none)" \
    "$(git -C ../olmecs rev-parse --short HEAD 2>/dev/null || echo none)" \
    "$rustc_ver" "$ghc_ver" "$gcc_ver" "$dotnet_ver"
} >>"$PROV"

echo
echo "wrote $OUT ($rows rows)"
echo "provenance appended to $PROV"
echo "load at end: $(cut -d' ' -f1 /proc/loadavg)"
echo
echo "NOTE: compare only rows taken at similar load. Above ~1.5 the numbers move"
echo "      by tens of percent and the ordering can invert."