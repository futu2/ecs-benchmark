#!/usr/bin/env bash
# Build the EnTT 4.0 column.
#
# Run inside the repo's Nix dev shell, which is where ENTT_INCLUDE comes from:
#
#   export XDG_CACHE_HOME=$PWD/.nix-cache-home
#   nix develop --offline -c ./cpp/EnttBench/build.sh
#
# No -march=native: every other column is compiled for generic x86-64, so a
# vector-width flag on this one would not be comparable (SCENARIOS.md fairness
# rules, RESULTS.md measurement hazards).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -z "${ENTT_INCLUDE:-}" ]; then
  echo "ENTT_INCLUDE is not set: enter the dev shell first (nix develop)." >&2
  exit 1
fi

mkdir -p "$here/build"
g++ -std=c++20 -O3 -DNDEBUG -I"$ENTT_INCLUDE" -o "$here/build/entt-benchmark" "$here/main.cpp"
