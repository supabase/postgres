{
  lib,
  stdenv,
  fetchFromGitHub,
  libsodium,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "supabase_vault";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=supabase_vault packageName=supabase/vault extractVersion=^v(?<version>.+)$ depType=no-wait
  upstreamLatestVersion = "0.3.2";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [
        libsodium
        postgresql
      ];

      src = fetchFromGitHub {
        owner = "supabase";
        repo = "vault";
        rev = "refs/tags/v${version}";
        inherit (versionData) hash;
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
      '';

      meta = with lib; {
        description = "Store encrypted secrets in PostgreSQL";
        homepage = "https://github.com/supabase/vault";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };

  # 0.2.8 and older have no library, so not every version has one to count.
  checkLibraries = false;

  installUpgradeScripts = ''
    install -D -t $ext sql/*.sql
  '';

  passthru.pgRegressTestName = "vault";
}
