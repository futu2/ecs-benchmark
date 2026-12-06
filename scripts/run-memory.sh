#!/usr/bin/env bash
# Peak resident memory per (framework, scale size), measured from outside.
#
#   ./scripts/run-memory.sh            # every side
#   ./scripts/run-memory.sh rust       # one side
#   SIDES="rust hs" ./scripts/run-memory.sh
#
# Why a separate file instead of a column in results/table.txt: timing rows are
# best-of-N and validated against results/checksums.txt, while a memory figure
# is a single run of the same process and has no checksum of its own. Merging
# them would put an unvalidated column inside the table that the checksum rule
# protects.
#
# The measurement is external on purpose. `/usr/bin/time -f %M` reports the
# child's peak RSS (VmHWM) and needs no cooperation from eleven drivers in four
# languages, so there is no code path in the benchmark that could forget to
# report it.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
export DOTNET_CLI_HOME=${DOTNET_CLI_HOME:-$root/.dotnet}
export NUGET_PACKAGES=${NUGET_PACKAGES:-$root/.nuget}
export LC_ALL=C

. "$root/scripts/lib.sh"

side=${1:-all}
OUT=${OUT:-results/memory.txt}
NEW_OUT="$OUT.new"
ERRLOG=results/errors.log
PROV=results/runs.log
PARTIAL=${ALLOW_PARTIAL:-0}
TAGS=${TAGS:-}
ONLY=${ONLY:-}

RUST_BIN=rust/target/release/ecs-benchmark
HS_BIN=hs/build
APECS_BIN=hs/build-apecs
CS_BIN=cs/FennecsBench/bin/Release/net10.0/ecs-benchmark-fennecs.dll
CPP_BIN=cpp/EnttBench/build/entt-benchmark

die() { echo "error: $*" >&2; rm -f "$NEW_OUT"; exit 2; }

# Same selection flags as run.sh: TAGS=scale, ONLY="scale-1000000".
if [ -n "$TAGS" ] || [ -n "$ONLY" ]; then
  SEL=$(selected_scenarios | paste -sd' ' -)
  [ -n "$SEL" ] || die "selection matched no scenario (TAGS='$TAGS' ONLY='$ONLY')"
  keep_sizes() {
    local out="" n
    for n in $1; do case " $SEL " in *" scale-$n "*) out="$out $n" ;; esac; done
    echo "$out"
  }
  scale_sizes=$(keep_sizes "$scale_sizes")
  hs_scale_sizes=$(keep_sizes "$hs_scale_sizes")
  apecs_scale_sizes=$(keep_sizes "$apecs_scale_sizes")
  cpp_scale_sizes=$(keep_sizes "$cpp_scale_sizes")
  cs_scale_sizes=$(keep_sizes "$cs_scale_sizes")
  [ -n "$scale_sizes$hs_scale_sizes$apecs_scale_sizes$cpp_scale_sizes$cs_scale_sizes" ] ||
    die "selection matched no scale size"
fi

TIME_BIN=${TIME_BIN:-$(command -v time)}
[ -n "$TIME_BIN" ] || die "no 'time' binary (GNU time is needed for %M)"
"$TIME_BIN" -f %M true >/dev/null 2>&1 || die "'$TIME_BIN -f %M' is not GNU time"

mkdir -p results
: >"$NEW_OUT"

# probe <command...> -- run once; sets PROBE_RC and, on success, PROBE_KB.
probe() {
  local tmp out
  tmp=$(mktemp)
  out=$(mktemp)
  "$TIME_BIN" -o "$tmp" -f %M "$@" >"$out" 2>>"$ERRLOG"
  PROBE_RC=$?
  PROBE_KB=$(tr -d ' ' <"$tmp")
  PROBE_OUT=$(cat "$out")
  rm -f "$tmp" "$out"
}

# A non-zero exit is recorded the same way the timing table records it
# (n/a:crash), because the cause is the same limit in the same driver: specs
# panics above 16 M, flecs segfaults at 64 M. Exit 127 is excluded -- that is a
# missing interpreter, never a framework limit, and recording it as a crash is
# how the C# column silently vanished once already.
row() { # row <label> <scenario> <entities|-> <command...>
  local label=$1 sc=$2 want_n=$3
  shift 3
  probe "$@"
  if [ "$PROBE_RC" -eq 0 ]; then
    # The Haskell scale drivers take a size on the command line. A binary built
    # before that argument existed ignores it and re-runs the whole sweep, which
    # makes every size report the same peak -- a wrong number that looks like a
    # stable one. Require exactly one row for the size that was asked for.
    if [ "$want_n" != "-" ]; then
      local got_lines
      got_lines=$(printf '%s\n' "$PROBE_OUT" | grep -cE "^ +$want_n ")
      if [ "$got_lines" -ne 1 ]; then
        die "$label $sc: expected one row for $want_n entities, got $got_lines (stale binary? rebuild with scripts/build.sh hs)"
      fi
    fi
    printf '%s|%s|%s\n' "$label" "$sc" "$PROBE_KB" >>"$NEW_OUT"
  elif [ "$PROBE_RC" -eq 127 ]; then
    die "$label $sc: command not found (exit 127) -- check PATH/build, this is not a framework limit"
  else
    printf '%s|%s|n/a:crash(rc=%s)\n' "$label" "$sc" "$PROBE_RC" >>"$NEW_OUT"
  fi
}

have() {
  [ -f "$1" ] && return 0
  if [ "$PARTIAL" = 1 ]; then
    echo "skip: $1 not built" >&2
    return 1
  fi
  die "missing $1 -- run scripts/build.sh first"
}

run_rust() {
  have "$RUST_BIN" || return 0
  for fw in $rust_frameworks; do
    for n in $scale_sizes; do
      row "$(label_for "$fw")" "scale-$n" - "$RUST_BIN" "$fw" "scale-$n"
    done
  done
}

run_hs() {
  have "$HS_BIN/ScaleBench" || return 0
  for n in $hs_scale_sizes; do
    row "olmecs" "scale-$n" "$n" "$HS_BIN/ScaleBench" "$n"
  done
}

run_apecs() {
  have "$APECS_BIN/ScaleBench" || return 0
  for n in $apecs_scale_sizes; do
    row "apecs 0.10.1" "scale-$n" "$n" "$APECS_BIN/ScaleBench" "$n"
  done
}

run_cpp() {
  have "$CPP_BIN" || return 0
  for n in $cpp_scale_sizes; do
    row "EnTT 4.0" "scale-$n" - "$CPP_BIN" "scale-$n"
  done
}

run_cs() {
  have "$CS_BIN" || return 0
  command -v dotnet >/dev/null 2>&1 || die "dotnet not on PATH"
  for n in $cs_scale_sizes; do
    row "fennecs 0.7.3" "scale-$n" - dotnet "$CS_BIN" "scale-$n"
  done
}

echo "peak RSS per world, $(date -Iseconds)"
case "$side" in
  all) run_rust; run_hs; run_apecs; run_cpp; run_cs ;;
  rust) run_rust ;;
  hs) run_hs ;;
  apecs) run_apecs ;;
  cpp) run_cpp ;;
  cs) run_cs ;;
  *) die "usage: $0 [all|rust|hs|apecs|cpp|cs]" ;;
esac

[ -s "$NEW_OUT" ] || die "no rows measured"

# Completeness: every expected pair must be present exactly once.
expected_count() {
  case "$side" in
    all)
      echo $((7 * 8 + $(echo $hs_scale_sizes | wc -w) + $(echo $apecs_scale_sizes | wc -w) + $(echo $cpp_scale_sizes | wc -w) + $(echo $cs_scale_sizes | wc -w)))
      ;;
    rust) echo $((7 * $(echo $scale_sizes | wc -w))) ;;
    hs) echo "$(echo $hs_scale_sizes | wc -w)" ;;
    apecs) echo "$(echo $apecs_scale_sizes | wc -w)" ;;
    cpp) echo "$(echo $cpp_scale_sizes | wc -w)" ;;
    cs) echo "$(echo $cs_scale_sizes | wc -w)" ;;
  esac
}
want=$(expected_count)
got=$(wc -l <"$NEW_OUT")
[ "$got" -eq "$want" ] || die "expected $want rows, measured $got"

dups=$(cut -d'|' -f1,2 "$NEW_OUT" | sort | uniq -d)
[ -z "$dups" ] || die "duplicate rows: $dups"

merged="$NEW_OUT.merged"
if [ "$side" != "all" ] && [ -f "$OUT" ]; then
  # Keep every row this run did not measure, keyed by framework|scenario. Keyed
  # by framework, a one-size run would delete the other seven sizes of the same
  # framework; keyed by nothing, a one-side run would delete the other sides.
  awk -F'|' 'NR == FNR { if (FNR == 1) next; drop[$1 "|" $2] = 1; next }
    !(($1 "|" $2) in drop)' \
    "$NEW_OUT" "$OUT" >"$merged"
  cat "$NEW_OUT" >>"$merged"
else
  cp "$NEW_OUT" "$merged"
fi
dups=$(cut -d'|' -f1,2 "$merged" | sort | uniq -d)
[ -z "$dups" ] || die "duplicate rows after merge: $dups"
{
  echo "framework|scenario|max_rss_kb"
  sort -t'|' -k1,2 "$merged"
} >"$NEW_OUT.sorted"
mv "$NEW_OUT.sorted" "$OUT"
rm -f "$NEW_OUT" "$merged"

load=$(cut -d' ' -f1 /proc/loadavg)
rustc_ver=$(rustc --version 2>/dev/null | awk '{print $2}')
ghc_ver=$(ghc --version 2>/dev/null | awk '{print $NF}')
gcc_ver=$(gcc -dumpfullversion 2>/dev/null)
dotnet_ver=$(dotnet --version 2>/dev/null)
printf '%s side=memory sides="%s" rows=%s selection="%s" load0=%s rustc=%s ghc=%s gcc=%s dotnet=%s\n' \
  "$(date -Iseconds)" "$side" "$want" "TAGS='${TAGS:-}' ONLY='${ONLY:-}'" "${load:-?}" \
  "${rustc_ver:-none}" "${ghc_ver:-none}" "${gcc_ver:-none}" "${dotnet_ver:-none}" >>"$PROV"

echo "wrote $OUT ($want rows)"
