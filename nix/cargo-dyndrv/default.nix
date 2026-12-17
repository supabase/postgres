# Experimental: per-crate builds of pgrx extensions with cargo-dyndrv
# (https://github.com/obsidiansystems/cargo-dyndrv).
#
# Every crate of the dependency graph becomes its own content-addressed
# derivation (Nix dynamic derivations), so a change to the extension source
# rebuilds only the extension crate instead of all ~180 units that
# `buildRustPackage` rebuilds.
#
# Requirements: Nix with `ca-derivations dynamic-derivations recursive-nix`
# enabled and a builder advertising the `builder-rpc-v0` system feature.
#
# Deliberately exposed only under `legacyPackages.dyndrv`: it is not in
# `packages`, `checks` or the `exts` sets, so nix flake check and
# nix-eval-jobs never evaluate it (it needs `builtins.outputOf`).
{ inputs, ... }:
{
  perSystem =
    {
      system,
      self',
      ...
    }:
    let
      pkgs = import inputs.nixpkgs {
        inherit system;
        overlays = [
          inputs.cargo-dyndrv.overlays.default
          # cargo-dyndrv does not yet cope with pgrx extensions; see the patch header.
          (_final: prev: {
            cargo-dyndrv = prev.cargo-dyndrv.overrideAttrs (old: {
              patches = (old.patches or [ ]) ++ [ ./pgrx-fixes.patch ];
            });
          })
        ];
      };
      rust-bin = inputs.rust-overlay.lib.mkRustBin { } pkgs;
    in
    {
      legacyPackages.dyndrv = {
        pg_jsonschema = pkgs.callPackage ./pg_jsonschema.nix {
          inherit rust-bin;
          cargoDyndrv = inputs.cargo-dyndrv;
          postgresql = self'.packages."postgresql_15";
        };
      };
    };
}
