{
  description = "Cross-framework ECS benchmark: Rust, C++, C#, and Haskell ECS libraries";

  # Design note: olmecs is NOT a flake input here.
  #
  # A `path:` input to a sibling checkout forces the whole thing to be a git
  # repo with the dependency committed, and makes a pure-evaluation failure the
  # first thing a new user hits. Instead the build script takes the path:
  #
  #   OLMECS_SRC=../olmecs ./scripts/build-hs.sh
  #
  # which is one env var, works from any layout, and lets you point the
  # benchmark at a modified olmecs checkout without a lock file dance.
  #
  # Rust is pinned through rust-overlay rather than taken from nixpkgs. That is
  # not fussiness: results/RESULTS.md §0.1 shows rustc 1.99.x and 1.100.x
  # miscompile bevy_ecs' query iteration, making every bevy scale-* row 1.5-3.5x
  # slow while leaving the other six frameworks untouched. A table measured with
  # the wrong rustc is silently wrong for exactly one column, so the compiler
  # version is part of the measurement protocol, not an implementation detail.
  #
  # Nix also provides the GHC that matches olmecs' compiler. Cargo still pins
  # its own crate versions, so wrapping it in a derivation would only add ways
  # to get the environment wrong.
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
    rust-overlay.url = "github:oxalica/rust-overlay";
  };

  outputs = {
    self,
    nixpkgs,
    rust-overlay,
  }: let
    systems = ["x86_64-linux" "aarch64-linux"];
    forEachSystem = f:
      nixpkgs.lib.genAttrs systems (system:
        f (import nixpkgs {
          inherit system;
          overlays = [(import rust-overlay)];
        }));
  in {
    devShells = forEachSystem (pkgs: {
      default = pkgs.mkShell {
        buildInputs = with pkgs; [
          # Haskell side: the compiler olmecs itself is built with, plus the
          # packages it links against (vector, transformers). GHC alone has
          # neither, and build.sh compiles olmecs from source with -i, so the
          # package database has to provide them.
          (haskell.packages.ghc914.ghcWithPackages (ps: [
            ps.vector
            ps.transformers
          ]))
          cabal-install
          # Rust side: pinned, because the compiler version changes the answer.
          (rust-bin.stable."1.95.0".default)
          # All three sides need pkg-config for transitive dependencies
          pkg-config
          # C++ side (EnTT): header-only library; the driver is built with g++.
          # EnTT's version is part of the measurement protocol, like rustc.
          gcc
          cmake
          gnumake
          entt
          # C# side (Arch/DefaultEcs): the SDK builds the drivers. Keep it in
          # the shell so the C# column uses the same pinned toolchain as the
          # rest of the table.
          dotnet-sdk_10
        ];
        # C++ drivers find EnTT through this, not through g++'s include path.
        shellHook = ''
          export ENTT_INCLUDE="${pkgs.entt}/include"
        '';
      };
    });

    formatter = forEachSystem (pkgs: pkgs.alejandra);
  };
}
