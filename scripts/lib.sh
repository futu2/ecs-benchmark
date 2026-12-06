#!/usr/bin/env bash
# Lists and labels shared by the harnesses. Sourced; never executed.
#
# run.sh (timing), run-memory.sh (peak RSS) and run-parallel.sh all have to
# agree on what a scenario is called and which label a framework carries. When
# they each kept their own copy they drifted: a framework renamed in one place
# silently became an extra column in another.

rust_frameworks="baseline hecs bevy shipyard specs legion flecs"

cs_scenarios="sparse-1 sparse-10 sparse-50 sparse-90 sparse-100 shapes-f32x2 shapes-f32x4 shapes-f32x8 three-components multi-query structural spawn bulk-spawn random-write fragmentation random-access lifecycle many-archetypes scale-1000 scale-10000 scale-100000 scale-1000000"

scenarios="sparse-1 sparse-10 sparse-50 sparse-90 sparse-100 shapes-f32x2 shapes-f32x4 shapes-f32x8 three-components multi-query structural spawn bulk-spawn random-write fragmentation random-access lifecycle many-archetypes scale-1000 scale-10000 scale-100000 scale-1000000 scale-4000000 scale-16000000 scale-32000000 scale-64000000"

# The size sweep, shared by the scale scenarios and the memory harness.
scale_sizes="1000 10000 100000 1000000 4000000 16000000 32000000 64000000"

# Sizes each non-Rust side runs in its scale sweep (apecs caps at 1 M because of
# its per-component cache, fennecs because of time/memory).
hs_scale_sizes="$scale_sizes"
apecs_scale_sizes="1000 10000 100000 1000000"
cs_scale_sizes="1000 10000 100000 1000000"
cpp_scale_sizes="$scale_sizes"

label_for() {
  case "$1" in
    baseline) echo "rust baseline" ;;
    hecs) echo "hecs 0.11" ;;
    bevy) echo "bevy_ecs 0.20" ;;
    shipyard) echo "shipyard 0.11" ;;
    specs) echo "specs 0.20" ;;
    legion) echo "legion 0.4" ;;
    flecs) echo "flecs 0.1" ;;
    *) echo "$1" ;;
  esac
}

# ---------------------------------------------------------------- selection
# Tags let a run measure a slice without editing the list: TAGS=scale runs the
# size sweep, TAGS=build the two construction scenarios, ONLY="sparse-10 spawn"
# an explicit pair. A filtered run always merges; it can never replace the
# table, because the rows it did not measure would silently disappear.

scenario_tags() {
  case "$1" in
    sparse-*) echo "hits iteration" ;;
    shapes-*) echo "shapes iteration width" ;;
    scale-*) echo "scale iteration size" ;;
    three-components | multi-query | fragmentation) echo "iteration" ;;
    many-archetypes) echo "iteration archetypes" ;;
    random-access) echo "random read" ;;
    random-write) echo "random write" ;;
    structural) echo "build structural mutate" ;;
    lifecycle) echo "iteration mutate" ;;
    spawn | bulk-spawn) echo "build construct" ;;
    *) echo "other" ;;
  esac
}

all_scenario_tags() {
  local sc
  for sc in $scenarios; do scenario_tags "$sc"; done | tr ' ' '\n' | grep -v '^$' | sort -u
}

# selected_scenarios -- scenario names after ONLY/TAGS, one per line.
selected_scenarios() {
  local sc t tags hit
  for sc in $scenarios; do
    if [ -n "${ONLY:-}" ]; then
      case " $ONLY " in *" $sc "*) echo "$sc" ;; esac
    elif [ -n "${TAGS:-}" ]; then
      tags=$(scenario_tags "$sc")
      hit=1
      for t in $TAGS; do
        case " $tags " in *" $t "*) ;; *) hit=0 ;; esac
      done
      [ "$hit" = 1 ] && echo "$sc"
    else
      echo "$sc"
    fi
  done
}

# Which scenarios a Haskell driver prints. Mirrors parse_hs; used only to skip a
# binary when the selection cannot contain any of its rows. If this table and
# parse_hs disagree the row filter still applies and validation fails loudly
# with "missing row", so a stale entry cannot produce a quietly wrong table.
hs_bench_scenarios() {
  case "$1" in
    SparseBench) echo "sparse-1 sparse-10 sparse-50 sparse-90 sparse-100" ;;
    ShapesBench) echo "shapes-f32x2 shapes-f32x4 shapes-f32x8" ;;
    ThreeBench) echo "three-components" ;;
    MultiBench) echo "multi-query" ;;
    StructuralBench) echo "structural" ;;
    SpawnBench) echo "spawn bulk-spawn" ;;
    RandomWriteBench) echo "random-write" ;;
    FragmentationBench) echo "fragmentation" ;;
    RandomBench) echo "random-access" ;;
    WorldBench) echo "many-archetypes" ;;
    LifecycleBench) echo "lifecycle" ;;
    ScaleBench) echo "scale-1000 scale-10000 scale-100000 scale-1000000 scale-4000000 scale-16000000 scale-32000000 scale-64000000" ;;
    *) echo "" ;;
  esac
}
