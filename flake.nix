{
  description = "Cross-framework ECS benchmark: Rust frameworks and dynamecs";

  # Design note: dynamecs is NOT a flake input here.
  #
  # A `path:` input to a sibling checkout forces the whole thing to be a git
  # repo with the dependency committed, and makes a pure-evaluation failure the
  # first thing a new user hits. Instead the build script takes the path:
  #
  #   DYNAMECS_SRC=../dynamecs ./scripts/build-hs.sh
  #
  # which is one env var, works from any layout, and lets you point the
  # benchmark at a modified dynamecs checkout without a lock file dance.
  #
  # Nix is used only to provide a GHC that matches dynamecs' compiler. The Rust
  # side is plain cargo, because cargo already pins its own dependencies and
  # wrapping it in a derivation only adds ways to get the environment wrong.
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";

  outputs = {self, nixpkgs}: let
    systems = ["x86_64-linux" "aarch64-linux"];
    forEachSystem = f:
      nixpkgs.lib.genAttrs systems (system: f (import nixpkgs {inherit system;}));
  in {
    devShells = forEachSystem (pkgs: {
      default = pkgs.mkShell {
        buildInputs = with pkgs; [
          # Haskell side
          haskell.packages.ghc914.ghc
          cabal-install
          # Rust side
          cargo
          rustc
          # Both need pkg-config for some transitive dependencies
          pkg-config
        ];
      };
    });

    formatter = forEachSystem (pkgs: pkgs.alejandra);
  };
}
