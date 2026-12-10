{
  pkgs,
  lib,
  stdenv,
  fetchFromGitHub,
  libsodium,
  postgresql,
  makeWrapper,
  switch-ext-version,
  latestOnly ? false,
}:
let
  pname = "supabase_vault";

  # renovate: datasource=github-tags depName=supabase_vault packageName=supabase/vault extractVersion=^v(?<version>.+)$ depType=no-wait
  upstreamLatestVersion = "0.3.2";

  # Load version configuration from external file
  allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};

  # Filter versions compatible with current PostgreSQL version
  supportedVersions = lib.filterAttrs (
    _: value: builtins.elem (lib.versions.major postgresql.version) value.postgresql
  ) allVersions;

  # Derived version information
  versions = lib.naturalSort (lib.attrNames supportedVersions);
  latestVersion = lib.last versions;
  versionsToUse =
    if latestOnly then
      { "${latestVersion}" = supportedVersions.${latestVersion}; }
    else
      supportedVersions;
  versionsBuilt = if latestOnly then [ latestVersion ] else versions;
  numberOfVersionsBuilt = builtins.length versionsBuilt;
  packages = builtins.attrValues (lib.mapAttrs (name: value: build name value.hash) versionsToUse);

  # Build function for individual pgsodium versions
  build =
    version: hash:

    stdenv.mkDerivation rec {
      inherit pname version;

      buildInputs = [
        libsodium
        postgresql
      ];

      src = fetchFromGitHub {
        owner = "supabase";
        repo = "vault";
        rev = "refs/tags/v${version}";
        inherit hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        # Install this version's base install script from its own source.
        # Newer sources drop deprecated base scripts (e.g. 0.3.2 removed
        # supabase_vault--0.2.8.sql), so the latest version's sql/ alone
        # can't install every packaged version.
        if [[ -f sql/${pname}--${version}.sql ]]; then
          install -D -t $out/share/postgresql/extension sql/${pname}--${version}.sql
        fi

      ''
      # for versions <= 0.2.8, we don't have a library to install
      + lib.optionalString (builtins.compareVersions "0.2.8" version < 0) ''
        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # For the latest version, copy the sql files
        if [[ "${version}" == "${latestVersion}" ]]; then
          install -D -t $out/share/postgresql/extension sql/*.sql
            {
              echo "default_version = '${latestVersion}'"
              cat $out/share/postgresql/extension/${pname}--${latestVersion}.control
            } > $out/share/postgresql/extension/${pname}.control
        fi
      '';

      meta = with lib; {
        description = "Store encrypted secrets in PostgreSQL";
        homepage = "https://github.com/supabase/vault";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };
in
assert import ./check-upstream-version.nix { inherit lib; } {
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
    # Point the generic library name at the latest version
    ln -sfn ${pname}-${latestVersion}${postgresql.dlSuffix} $out/lib/${pname}${postgresql.dlSuffix}

    makeWrapper ${lib.getExe switch-ext-version} $out/bin/switch_${pname}_version \
      --prefix EXT_WRAPPER : "$out" --prefix EXT_NAME : "${pname}"
  '';

  passthru = {
    perVersion = lib.mapAttrs (name: value: build name value.hash) versionsToUse;
    versions = versionsBuilt;
    numberOfVersions = numberOfVersionsBuilt;
    inherit pname latestOnly;
    version =
      if latestOnly then
        latestVersion
      else
        "multi-" + lib.concatStringsSep "-" (map (v: lib.replaceStrings [ "." ] [ "-" ] v) versions);
    pgRegressTestName = "vault";
  };
}
