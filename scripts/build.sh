#!/usr/bin/env bash
# Build every benchmark in this repo.
#
#   ./scripts/build.sh            # both sides
#   ./scripts/build.sh rust       # Rust only
#   ./scripts/build.sh hs         # Haskell only
#
# The Haskell side needs to know where dynamecs is. It defaults to the sibling
# checkout; override with DYNAMECS_SRC if the layout differs.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

what=${1:-all}
dynamecs_src=${DYNAMECS_SRC:-../dynamecs}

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
  echo "   rust/target/release/ecs-comparison"
}

build_hs() {
  echo "== Haskell =="
  if [ ! -d "$dynamecs_src/src/Dynamecs" ]; then
    echo "   dynamecs not found at $dynamecs_src" >&2
    echo "   set DYNAMECS_SRC=/path/to/dynamecs" >&2
    exit 1
  fi
  ghc_bin=${GHC:-ghc}
  out="$root/hs/build"
  mkdir -p "$out"

  # dynamecs depends on `vector`, and a bare GHC does not have it. GHC_PKG_DB
  # lets the caller point at a package database that does; without it we rely
  # on the compiler's own (true for a nix-shell or a GHC configured with vector).
  dbargs=()
  if [ -n "${GHC_PKG_DB:-}" ]; then
    dbargs=(-package-db "$GHC_PKG_DB")
  fi

  for src in "$root"/hs/bench/*.hs; do
    name=$(basename "$src" .hs)
    echo "   $name"
    "$ghc_bin" -O2 -threaded -rtsopts "${dbargs[@]}" \
      -i"$dynamecs_src/src" \
      -outputdir "$out/obj/$name" \
      -o "$out/$name" \
      "$src"
  done
  echo "   $out/*"
}

case "$what" in
  rust) build_rust ;;
  hs) build_hs ;;
  all)
    build_rust
    build_hs
    ;;
  *)
    echo "usage: $0 [all|rust|hs]" >&2
    exit 2
    ;;
esac

echo
echo "next: ./scripts/run.sh"
