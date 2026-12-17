# Build the cdylib of a pgrx extension crate by crate with cargo-dyndrv.
#
# Limitations (tracked in the PR description):
# - produces only `lib<name>.so`; SQL schema generation (`cargo pgrx schema`)
#   and control file install are not handled yet
# - cargo-dyndrv rejects units with several crate types, so `crate-type` is
#   narrowed to cdylib and the crate is built with `--lib`
{
  lib,
  cargoDyndrv,
  callPackage,
  makeRustPlatform,
  rust-bin,
  llvmPackages,
  rustfmt,
}:
{
  pname,
  version,
  src,
  postgresql,
  pgrxVersion,
  rustVersion,
  pgMajor ? lib.versions.major postgresql.version,
}:
let
  toolchain = rust-bin.stable.${rustVersion}.default;
  rustPlatform = makeRustPlatform {
    cargo = toolchain;
    rustc = toolchain;
  };
  buildDynamicCrate = callPackage ./build-crate-wrapper.nix {
    inherit cargoDyndrv rustPlatform;
  };
  clang = llvmPackages.clang;
in
buildDynamicCrate {
  inherit pname version src;
  cargoLock.lockFile = "${src}/Cargo.lock";
  postPatch = ''
    substituteInPlace Cargo.toml \
      --replace-fail 'crate-type = ["cdylib", "lib"]' 'crate-type = ["cdylib"]'
  '';
  cargoBuildFlags = [
    "--lib"
    "--no-default-features"
    "--features"
    "pg${pgMajor}"
  ];
  outputs = [ pname ];
  # `cargo --unit-graph` is unstable (-Z unstable-options); allow it on the stable toolchain.
  env.RUSTC_BOOTSTRAP = "1";
  # pgrx-pg-sys runs bindgen in its build script; give it what it needs
  # without a $PGRX_HOME created by `cargo pgrx init`.
  extern."registry+https://github.com/rust-lang/crates.io-index#pgrx-pg-sys@${pgrxVersion}" = {
    path = [ "${lib.getBin rustfmt}/bin" ];
    env = {
      PGRX_PG_CONFIG_PATH = "${postgresql.pg_config or postgresql}/bin/pg_config";
      LIBCLANG_PATH = "${lib.getLib llvmPackages.libclang}/lib";
      BINDGEN_EXTRA_CLANG_ARGS = "${builtins.readFile "${clang}/nix-support/cc-cflags"} ${builtins.readFile "${clang}/nix-support/libc-cflags"}";
      PGRX_PG_SYS_SKIP_BINDING_REWRITE = "1";
    };
  };
}
