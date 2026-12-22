# Per-crate pgrx build with cargo-dyndrv: cdylib, SQL from the pgrx_embed binary, install layout.
{
  lib,
  stdenv,
  runCommand,
  makeRustPlatform,
  buildDynamicCrate,
  rust-bin,
  llvmPackages,
  rustfmt,
  binutils,
  removeReferencesTo,
}:
{
  pname,
  version,
  src,
  postgresql,
  pgrxVersion,
  # >= 1.84 for cargo-dyndrv
  rustVersion,
  pgMajor ? lib.versions.major postgresql.version,
  postInstall ? "",
  meta ? { },
}:
let
  toolchain = rust-bin.stable.${rustVersion}.default;
  rustPlatform = makeRustPlatform {
    cargo = toolchain;
    rustc = toolchain;
  };
  build = buildDynamicCrate.override { inherit rustPlatform; };
  clang = llvmPackages.clang;

  # bindgen inputs for pgrx-pg-sys, normally set up by `cargo pgrx init`
  extern."registry+https://github.com/rust-lang/crates.io-index#pgrx-pg-sys@${pgrxVersion}" = {
    path = [ "${lib.getBin rustfmt}/bin" ];
    env = {
      PGRX_PG_CONFIG_PATH = "${postgresql}/bin/pg_config";
      LIBCLANG_PATH = "${lib.getLib llvmPackages.libclang}/lib";
      BINDGEN_EXTRA_CLANG_ARGS = "${builtins.readFile "${clang}/nix-support/cc-cflags"} ${builtins.readFile "${clang}/nix-support/libc-cflags"}";
      PGRX_PG_SYS_SKIP_BINDING_REWRITE = "1";
    };
  };

  common = {
    inherit
      pname
      version
      src
      extern
      ;
    cargoLock.lockFile = "${src}/Cargo.lock";
    # --unit-graph is unstable
    env.RUSTC_BOOTSTRAP = "1";
  };
  features = [
    "--no-default-features"
    "--features"
    "pg${pgMajor}"
  ];
  narrowCrateType = to: ''
    substituteInPlace Cargo.toml \
      --replace-fail 'crate-type = ["cdylib", "lib"]' 'crate-type = ["${to}"]'
  '';

  cdylib = build (
    common
    // {
      postPatch = narrowCrateType "cdylib";
      cargoBuildFlags = [ "--lib" ] ++ features;
      outputs = [ pname ];
    }
  );

  # generated like `cargo pgrx schema` does
  embedMain =
    runCommand "${pname}-${version}-pgrx-embed-main.rs"
      {
        nativeBuildInputs = [ binutils ];
      }
      ''
        lib=$(find -L ${cdylib} -name '*.so' | head -n1)
        test -n "$lib" || { echo "no cdylib in ${cdylib}"; exit 1; }
        {
          echo 'fn main() {'
          echo '  ${pname}::__pgrx_marker();'
          echo '  let mut entities = Vec::new();'
          echo '  let control_file = ::pgrx::pgrx_sql_entity_graph::ControlFile::try_from(std::path::PathBuf::from("${src}/${pname}.control")).expect(".control file should properly formatted");'
          echo '  entities.push(::pgrx::pgrx_sql_entity_graph::SqlGraphEntity::ExtensionRoot(control_file));'
          nm -D --defined-only "$lib" | awk '$3 ~ /^__pgrx_internals/ { print $3 }' | sort -u | while read -r sym; do
            echo "  { extern \"Rust\" { fn $sym() -> ::pgrx::pgrx_sql_entity_graph::SqlGraphEntity; } entities.push(unsafe { $sym() }); }"
          done
          if grep -q '^module_pathname' ${src}/${pname}.control; then versioned=false; else versioned=true; fi
          echo "  let pgrx_sql = ::pgrx::pgrx_sql_entity_graph::PgrxSql::build(entities.into_iter(), \"${pname}\".to_string(), $versioned).expect(\"SQL generation error\");"
          echo '  pgrx_sql.write(&mut std::io::stdout()).expect("Could not write SQL to stdout");'
          echo '}'
        } > $out
      '';

  embed = build (
    common
    // {
      pname = "${pname}-pgrx-embed";
      # only prints SQL; fat LTO got it OOM-killed on CI
      env = common.env // {
        CARGO_PROFILE_RELEASE_LTO = "off";
        CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
        CARGO_PROFILE_RELEASE_DEBUG = "0";
      };
      postPatch = ''
        ${narrowCrateType "lib"}
        cp ${embedMain} src/bin/pgrx_embed.rs
      '';
      cargoBuildFlags = [
        "--bin"
        "pgrx_embed_${pname}"
      ]
      ++ features;
      outputs = [ "pgrx_embed_${pname}" ];
    }
  );

  sql =
    runCommand "${pname}-${version}.sql"
      {
        CARGO_PKG_VERSION = version;
        # read at run time by the embed binary
        PGRX_CONTROL_SRC = src;
      }
      ''
        bin=$(find -L ${embed} -type f -executable | head -n1)
        test -n "$bin" || { echo "no pgrx_embed binary in ${embed}"; exit 1; }
        # strip store paths from pgrx's source-location comments
        "$bin" | sed -E 's|/nix/store/[a-z0-9]{32}-[^/]*/||g' > $out
      '';
in
stdenv.mkDerivation {
  inherit
    pname
    version
    src
    postInstall
    meta
    ;
  nativeBuildInputs = [ removeReferencesTo ];
  # postgres-env reads `.debug` of every extension
  separateDebugInfo = true;
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib $out/share/postgresql/extension
    cp -L $(find -L ${cdylib} -name '*.so' | head -n1) $out/lib/${pname}${postgresql.dlSuffix}
    cp ${sql} $out/share/postgresql/extension/${pname}--${version}.sql
    # rustc embeds crate source paths that would pull the build into the closure
    so=$out/lib/${pname}${postgresql.dlSuffix}
    for p in $(grep -aoE '/nix/store/[a-z0-9]{32}-[^/ "]+' "$so" | sort -u | grep -E -- '-src$|-source$|-source-src$|pgrx-pg-sys|cargo-dyndrv'); do
      remove-references-to -t "$p" "$so"
    done
    sed "s/@CARGO_VERSION@/${version}/" ${pname}.control > $out/share/postgresql/extension/${pname}.control
    runHook postInstall
  '';
  passthru = { inherit cdylib embed sql; };
}
