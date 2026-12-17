{
  lib,
  pkgs,
  stdenv,
  callPackage,
  callPackages,
  fetchFromGitHub,
  postgresql,
  rust-bin,
  makeWrapper,
  switch-ext-version,
  latestOnly ? false,
}:
let
  pname = "pg_jsonschema";

  # renovate: datasource=github-tags depName=pg_jsonschema packageName=supabase/pg_jsonschema extractVersion=^v(?<version>.+)$ depType=no-wait
  upstreamLatestVersion = "0.3.3";
  postInstallFor = version: ''
    mv $out/lib/${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

    create_control_files() {
      sed -e "/^default_version =/d" \
          -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
        ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      rm $out/share/postgresql/extension/${pname}.control

      if [[ "${version}" == "${latestVersion}" ]]; then
        {
          echo "default_version = '${latestVersion}'"
          cat $out/share/postgresql/extension/${pname}--${latestVersion}.control
        } > $out/share/postgresql/extension/${pname}.control
        ln -sfn ${pname}-${latestVersion}${postgresql.dlSuffix} $out/lib/${pname}${postgresql.dlSuffix}
      fi
    }

    create_control_files
  '';

  # pgrx >= 0.12 has the pgrx_embed binary that cargo-dyndrv's SQL generation relies on.
  # On Linux the release is built crate by crate, see nix/cargo-dyndrv/.
  useDyndrv = pgrxVersion: stdenv.hostPlatform.isLinux && lib.versionAtLeast pgrxVersion "0.12.0";
  # cargo-dyndrv does not work with the 1.80.0 pinned for this release.
  dyndrvRustVersion = "1.88.0";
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
      mkDynamicPgrxExtension = callPackage ../../cargo-dyndrv/mkDynamicPgrxExtension.nix {
        inherit rust-bin;
      };
      lockFile =
        if builtins.pathExists "${src}/Cargo.lock" then "${src}/Cargo.lock" else ./Cargo-${version}.lock;
    in
    if useDyndrv pgrxVersion then
      mkDynamicPgrxExtension {
        inherit
          pname
          version
          src
          postgresql
          pgrxVersion
          ;
        rustVersion = dyndrvRustVersion;
        postInstall = postInstallFor version;
        meta = with lib; {
          description = "JSON Schema Validation for PostgreSQL";
          homepage = "https://github.com/supabase/${pname}";
          platforms = postgresql.meta.platforms;
          license = licenses.postgresql;
        };
      }
    else
      mkPgrxExtension rec {
        inherit
          pname
          version
          postgresql
          src
          ;

        postPatch =
          if builtins.pathExists ./Cargo-${version}.lock then
            ''
              ln -s ${./Cargo-${version}.lock} Cargo.lock
            ''
          else
            "";

        nativeBuildInputs = [ cargo ];
        buildInputs = [ postgresql ];
        CARGO = "${cargo}/bin/cargo";
        #darwin env needs PGPORT to be unique for build to not clash with other pgrx extensions
        env = lib.optionalAttrs stdenv.isDarwin {
          POSTGRES_LIB = "${postgresql}/lib";
          RUSTFLAGS = "-C link-arg=-undefined -C link-arg=dynamic_lookup";
          PGPORT = toString (
            5441
            + (if builtins.match ".*_.*" postgresql.version != null then 1 else 0)
            # +1 for OrioleDB
            + ((builtins.fromJSON (builtins.substring 0 2 postgresql.version)) - 15) * 2
          ); # +2 for each major version
        };

        cargoLock = {
          inherit lockFile;
          allowBuiltinFetchGit = false;
        };

        preCheck = ''
          export PGRX_HOME=$(mktemp -d)
          export NIX_PGLIBDIR=$PGRX_HOME/${lib.versions.major postgresql.version}/lib
          ${lib.getExe pkgs.rsync} --chmod=ugo+w -a ${postgresql}/ ${postgresql.lib}/ $PGRX_HOME/${lib.versions.major postgresql.version}/
          cargo pgrx init --pg${lib.versions.major postgresql.version} $PGRX_HOME/${lib.versions.major postgresql.version}/bin/pg_config
        '';

        # Tests are disabled because pgrx tests require
        # `cargo pgrx install --test` which fails in the nix sandbox due to
        # write permission restrictions. Unlike pg_graphql which has a custom
        # installcheck script, pg_jsonschema only has pgrx cargo tests.
        # See: https://github.com/supabase/pg_jsonschema/blob/v0.3.3/src/lib.rs#L45-L195
        doCheck = false;

        postInstall = postInstallFor version;

        meta = with lib; {
          description = "JSON Schema Validation for PostgreSQL";
          homepage = "https://github.com/supabase/${pname}";
          platforms = postgresql.meta.platforms;
          license = licenses.postgresql;
        };
      };
  allVersions = (builtins.fromJSON (builtins.readFile ../versions.json)).${pname};
  supportedVersions = lib.filterAttrs (
    _: value: builtins.elem (lib.versions.major postgresql.version) value.postgresql
  ) allVersions;
  versions = lib.naturalSort (lib.attrNames supportedVersions);
  latestVersion = lib.last versions;
  versionsToUse =
    if latestOnly then
      { "${latestVersion}" = supportedVersions.${latestVersion}; }
    else
      supportedVersions;
  packages = builtins.attrValues (
    lib.mapAttrs (name: value: build name value.hash value.rust value.pgrx) versionsToUse
  );
  versionsBuilt = if latestOnly then [ latestVersion ] else versions;
  numberOfVersionsBuilt = builtins.length versionsBuilt;
in
assert import ../check-upstream-version.nix { inherit lib; } {
  inherit pname upstreamLatestVersion;
};
pkgs.buildEnv {
  name = pname;
  paths = packages;
  nativeBuildInputs = [ makeWrapper ];
  pathsToLink = [
    "/lib"
    "/share/postgresql/extension"
  ];
  postBuild = ''
    # checks
    (set -x
       test "$(ls -A $out/lib/${pname}*${postgresql.dlSuffix} | wc -l)" = "${
         toString (numberOfVersionsBuilt + 1)
       }"
    )

    create_sql_files() {
      PREVIOUS_VERSION=""
      while IFS= read -r i; do
        sed -i 's/CREATE  FUNCTION/CREATE OR REPLACE FUNCTION/g' "$i"
        FILENAME=$(basename "$i")
        DIRNAME=$(dirname "$i")
        VERSION="$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+' <<< $FILENAME)"
        if [[ "$PREVIOUS_VERSION" != "" ]]; then
          echo "Processing $i"
          MIGRATION_FILENAME="$DIRNAME/''${FILENAME/$VERSION/$PREVIOUS_VERSION--$VERSION}"
          cp "$i" "$MIGRATION_FILENAME"
        fi
        PREVIOUS_VERSION="$VERSION"
      done < <(find $out -name '*.sql' | sort -V)
    }

    create_sql_files

    makeWrapper ${lib.getExe switch-ext-version} $out/bin/switch_${pname}_version \
      --prefix EXT_WRAPPER : "$out" --prefix EXT_NAME : "${pname}"
  '';

  passthru = {
    perVersion = lib.mapAttrs (name: value: build name value.hash value.rust value.pgrx) versionsToUse;
    versions = versionsBuilt;
    numberOfVersions = numberOfVersionsBuilt;
    inherit pname latestOnly;
    version =
      if latestOnly then
        latestVersion
      else
        "multi-" + lib.concatStringsSep "-" (map (v: lib.replaceStrings [ "." ] [ "-" ] v) versions);
  };
}
