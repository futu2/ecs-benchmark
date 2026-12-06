#!/usr/bin/env bash
# Build every benchmark in this repo.
#
#   ./scripts/build.sh            # both sides
#   ./scripts/build.sh rust       # Rust only
#   ./scripts/build.sh hs         # olmecs only
#   ./scripts/build.sh apecs      # apecs only
#
# The Haskell sides need to know where olmecs and apecs are. It defaults to the sibling
# checkout; override with OLMECS_SRC if the layout differs.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

what=${1:-all}
olmecs_src=${OLMECS_SRC:-../olmecs}
# apecs is vendored as a checkout of https://github.com/jonascarpay/apecs; the
# library lives in the `apecs/` subdirectory of that repository.
apecs_src=${APECS_SRC:-../apecs/apecs}

build_rust() {
  echo "== Rust =="
  export CARGO_HOME=${CARGO_HOME:-$HOME/.cargo}
  if ! command -v cargo >/dev/null 2>&1; then
    echo "   cargo not found on PATH." >&2
    echo "   Enter the dev shell first:  nix develop" >&2
    echo "   or point CARGO at it:       CARGO=/path/to/cargo $0 rust" >&2
    return 1
  fi

  # Toolchain check. This is not cosmetic: rustc 1.99.x and 1.100.x miscompile
  # bevy_ecs' query iteration and make every `scale-*` row 1.5-3x slower, while
  # leaving the other six frameworks untouched. A table built with one of those
  # is silently wrong for exactly one column. See results/RESULTS.md.
  local rv
  rv=$("${RUSTC:-rustc}" --version 2>/dev/null | awk '{print $2}')
  echo "   rustc $rv"
  case "$rv" in
    1.95.*) ;;
    "")
      echo "   WARNING: could not determine rustc version." >&2
      ;;
    *)
      echo "   WARNING: this benchmark was measured with rustc 1.95.x." >&2
      echo "   rustc $rv is known to miscompile bevy_ecs: its scale-* rows come" >&2
      echo "   out 1.5-3x too slow (1.99.1 -> 1.84 vs 1.95.0 -> 0.53 ns/entity at" >&2
      echo "   1 M on this machine). Other frameworks are unaffected, so mixing" >&2
      echo "   toolchains corrupts the comparison rather than shifting it." >&2
      echo "   Set RUSTC=/path/to/rustc-1.95 or ALLOW_ANY_RUSTC=1 to proceed." >&2
      [ "${ALLOW_ANY_RUSTC:-0}" = "1" ] || return 1
      ;;
  esac

  (cd rust && "${CARGO:-cargo}" build --release) || return 1
  echo "   rust/target/release/ecs-benchmark"
}

build_hs() {
  echo "== Haskell =="
  if [ ! -d "$olmecs_src/src/Olmecs" ]; then
    echo "   olmecs not found at $olmecs_src" >&2
    echo "   set OLMECS_SRC=/path/to/olmecs" >&2
    exit 1
  fi
  ghc_bin=${GHC:-ghc}
  out="$root/hs/build"
  mkdir -p "$out"

  # olmecs depends on `vector`, and a bare GHC does not have it. GHC_PKG_DB
  # lets the caller point at a package database that does; without it we rely
  # on the compiler's own (true for a nix-shell or a GHC configured with vector).
  dbargs=()
  if [ -n "${GHC_PKG_DB:-}" ]; then
    dbargs=(-package-db "$GHC_PKG_DB")
  fi

  # One object directory for the whole side: the library objects are the same
  # for every driver, so GHC reuses them. Per-driver directories recompile all
  # of olmecs once per driver (twelve times) on every rebuild.
  for src in "$root"/hs/bench/*.hs; do
    name=$(basename "$src" .hs)
    echo "   $name"
    "$ghc_bin" -O2 -threaded -rtsopts "${dbargs[@]}" \
      -i"$olmecs_src/src" \
      -outputdir "$out/obj" \
      -o "$out/$name" \
      "$src"
  done
  echo "   $out/*"
}

build_apecs() {
  echo "== apecs =="
  if [ ! -d "$apecs_src/src/Apecs" ]; then
    echo "   apecs not found at $apecs_src" >&2
    echo "   set APECS_SRC=/path/to/apecs/apecs" >&2
    return 1
  fi
  ghc_bin=${GHC:-ghc}
  out="$root/hs/build-apecs"
  mkdir -p "$out"

  dbargs=()
  if [ -n "${GHC_PKG_DB:-}" ]; then
    dbargs=(-package-db "$GHC_PKG_DB")
  fi

  # apecs is compiled from source with -i, exactly like olmecs, so the package
  # database only has to provide the boot libraries and `vector`.
  # Shared object directory, same reason as build_hs.
  for src in "$root"/hs/apecs/*.hs; do
    name=$(basename "$src" .hs)
    echo "   $name"
    "$ghc_bin" -O2 -threaded -rtsopts "${dbargs[@]}" \
      -i"$apecs_src/src" \
      -outputdir "$out/obj" \
      -o "$out/$name" \
      "$src"
  done
  echo "   $out/*"
}

build_cs() {
  echo "== C# (fennecs) =="
  if ! command -v dotnet >/dev/null 2>&1; then
    echo "   dotnet not found on PATH. Enter the dev shell first: nix develop" >&2
    return 1
  fi
  # Keep NuGet and the SDK home inside the repo so a sandboxed/offline run
  # does not depend on ~/.nuget or ~/.dotnet. The first build needs network
  # (or a warm cache); after that `--offline` works.
  (
    cd "$root/cs/FennecsBench" &&
    DOTNET_CLI_HOME="$root/.dotnet" \
    NUGET_PACKAGES="$root/.nuget" \
    dotnet build -c Release --nologo
  ) || return 1
  echo "   $root/cs/FennecsBench/bin/Release/net10.0/ecs-benchmark-fennecs.dll"
}

build_cpp() {
  echo "== C++ (EnTT) =="
  if [ -z "${ENTT_INCLUDE:-}" ] || ! command -v g++ >/dev/null 2>&1; then
    echo "   g++/EnTT not found. Enter the dev shell first: nix develop" >&2
    return 1
  fi
  # Header-only EnTT: the driver compiles against $ENTT_INCLUDE, and the
  # compiler version is part of the measurement protocol just like rustc's.
  "$root/cpp/EnttBench/build.sh" || return 1
  echo "   $root/cpp/EnttBench/build/entt-benchmark"
}

case "$what" in
  rust) build_rust ;;
  hs) build_hs ;;
  apecs) build_apecs ;;
  cs) build_cs ;;
  cpp) build_cpp ;;
  all)
    build_rust
    build_hs
    build_apecs
    build_cs
    build_cpp
    ;;
  *)
    echo "usage: $0 [all|rust|hs|apecs|cs|cpp]" >&2
    exit 2
    ;;
esac

echo
echo "next: ./scripts/run.sh"

