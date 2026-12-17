# cargo-dyndrv's buildDynamicCrate with rustc/cargo of the extension's toolchain.
#
# `cargo metadata` and `cargo --unit-graph` still come from nixpkgs' (recent)
# cargo: cargo 1.80 prints package ids in a format cargo-dyndrv cannot match
# between the two. rustc, which does the compiling, is the pinned one.
{
  callPackage,
  cargoDyndrv,
  rustPlatform,
}:
callPackage "${cargoDyndrv}/nix/build-crate.nix" { inherit rustPlatform; }
