{
  callPackages,
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  rust-bin,
  rsync,
  mkMultiVersionExtension,
}:

let
  pname = "pg_graphql";

  # renovate: datasource=github-tags depName=pg_graphql packageName=supabase/pg_graphql extractVersion=^v(?<version>.+)$ depType=no-wait
  upstreamLatestVersion = "1.6.3";
  build =
    version: hash: rustVersion: pgrxVersion:
    let
      cargo = rust-bin.stable.${rustVersion}.default;
      mkPgrxExtension = callPackages ../../cargo-pgrx/mkPgrxExtension.nix {
        inherit rustVersion pgrxVersion rust-bin;
      };
      src = fetchFromGitHub {
        owner = "supabase";
        repo = pname;
        rev = "v${version}";
        inherit hash;
      };
      lockFile =
        if builtins.pathExists "${src}/Cargo.lock" then "${src}/Cargo.lock" else ./Cargo-${version}.lock;
    in
    mkPgrxExtension (
      rec {
        inherit
          pname
          version
          postgresql
          src
          ;

        nativeBuildInputs = [ cargo ];
        buildInputs = [ postgresql ];

        CARGO = "${cargo}/bin/cargo";

        cargoLock = {
          inherit lockFile;
        };
        # Setting RUSTFLAGS in env to ensure it's available for all phases
        env = lib.optionalAttrs stdenv.isDarwin {
          POSTGRES_LIB = "${postgresql}/lib";
          RUSTFLAGS = "-C link-arg=-undefined -C link-arg=dynamic_lookup";
          NIX_BUILD_CORES = "4";
          CARGO_BUILD_JOBS = "4";
        };

        CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_DEBUG = true;

        postInstall = ''
          mv $out/lib/${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

          create_control_files() {
            sed -e "/^default_version =/d" \
                -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
              ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
            rm $out/share/postgresql/extension/${pname}.control
          }

          create_control_files
        '';

        pgrxBinaryName = if builtins.compareVersions "0.7.4" pgrxVersion >= 0 then "pgx" else "pgrx";

        preCheck = ''
          export PGRX_HOME="$(mktemp -d)"
          export PG_VERSION="${lib.versions.major postgresql.version}"
          export NIX_PGLIBDIR="$PGRX_HOME/$PG_VERSION/lib"
          export PATH="$PGRX_HOME/$PG_VERSION/bin:$PATH"
          ${lib.getExe rsync} --chmod=ugo+w -a ${postgresql}/ ${postgresql.lib}/ "$PGRX_HOME/$PG_VERSION/"
          cargo ${pgrxBinaryName} init "--pg$PG_VERSION" "$PGRX_HOME/$PG_VERSION/bin/pg_config"
          cargo ${pgrxBinaryName} install --release --features "pg$PG_VERSION"
        '';

        doCheck = true;

        checkPhase = ''
          runHook preCheck
          bash -x ./bin/installcheck
          runHook postCheck
        '';

        meta = with lib; {
          description = "GraphQL support for PostreSQL";
          homepage = "https://github.com/supabase/${pname}";
          license = licenses.postgresql;
          inherit (postgresql.meta) platforms;
        };
      }
      // lib.optionalAttrs (builtins.compareVersions "1.2.0" version >= 0) {
        # Add missing Cargo.lock
        patches = [ ./0001-Add-missing-Cargo.lock-${version}.patch ];

        cargoLock = {
          lockFile = ./Cargo-${version}.lock;
          outputHashes = {
            "pgx-contrib-spiext-0.1.0" =
              if (version == "1.2.0") then
                "sha256-sUokKg8Jaf2/faXlHg1ui2pyJ05jdGxxgeJzhPOds9M="
              else
                "sha256-1hAA8DnCYkKDRdIDXrJzo59+sCz4i+oI9CPN+Ti6jWA=";
          };
        };
      }
    );
in
mkMultiVersionExtension {
  inherit pname upstreamLatestVersion;
  build = version: versionData: build version versionData.hash versionData.rust versionData.pgrx;

  # pgrx writes a full install script for each version and no upgrade scripts.
  # Drop the event triggers first, because their functions are replaced.
  synthesizeUpgrades.preamble = ''
    DROP EVENT TRIGGER IF EXISTS graphql_watch_ddl CASCADE;
    DROP EVENT TRIGGER IF EXISTS graphql_watch_drop CASCADE;
  '';

  # 1.5.1-mergeless sorts between 1.5.1 and 1.5.4, so the upgrade chain goes 1.5.1, 1.5.1-mergeless, 1.5.4.
  # 1.5.1 also upgrades straight to 1.5.4, the same way 1.5.1-mergeless does.
  postBuild = ''
    if [[ -f $ext/pg_graphql--1.5.1-mergeless--1.5.4.sql ]]; then
      cp $ext/pg_graphql--1.5.1-mergeless--1.5.4.sql $ext/pg_graphql--1.5.1--1.5.4.sql
    fi
  '';
}
