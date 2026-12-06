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
