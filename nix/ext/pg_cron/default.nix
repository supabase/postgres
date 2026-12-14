{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "pg_cron";

  # Legacy bare extversion strings mapped to their schema-identical canonical
  # version. Shared via passthru so the test can't drift from this table.
  legacyVersions = {
    "1.0" = "1.0.0";
    "1.1" = "1.1.0";
    "1.2" = "1.2.0";
    "1.3" = "1.3.1";
    "1.4" = "1.4.0";
    "1.4-1" = "1.4.2";
    "1.5" = "1.5.2";
    "1.6" = "1.6.4";
  };
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pg_cron packageName=citusdata/pg_cron extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "1.6.4";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "citusdata";
        repo = pname;
        rev = versionData.rev or "v${version}";
        inherit (versionData) hash;
      };

      patches = map (p: ./. + "/${p}") (versionData.patches or [ ]);

      buildPhase = ''
        make PG_CONFIG=${postgresql}/bin/pg_config
      '';

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install versioned library
        install -Dm755 ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create versioned control file with modified module path
        sed -e "/^default_version =/d" \
            -e "/^schema =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Run Cron jobs through PostgreSQL";
        homepage = "https://github.com/citusdata/pg_cron";
        changelog = "https://github.com/citusdata/pg_cron/raw/v${version}/CHANGELOG.md";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };

  # Upstream names its scripts by SQL version, like 1.5--1.6.
  # We name them by the release that first shipped that SQL, like 1.5.2--1.6.4.
  installUpgradeScripts = ''
    cp ${pname}.sql $ext/${pname}--1.0.0.sql
    find . -name '${pname}--*--*.sql' -exec install -Dm644 {} $ext/ \;
    mv $ext/pg_cron--1.0--1.1.sql $ext/pg_cron--1.0.0--1.1.0.sql
    mv $ext/pg_cron--1.1--1.2.sql $ext/pg_cron--1.1.0--1.2.0.sql
    mv $ext/pg_cron--1.2--1.3.sql $ext/pg_cron--1.2.0--1.3.1.sql
    mv $ext/pg_cron--1.3--1.4.sql $ext/pg_cron--1.3.1--1.4.0.sql
    mv $ext/pg_cron--1.4--1.4-1.sql $ext/pg_cron--1.4.0--1.4.1.sql
    mv $ext/pg_cron--1.4-1--1.5.sql $ext/pg_cron--1.4.2--1.5.2.sql
    mv $ext/pg_cron--1.5--1.6.sql $ext/pg_cron--1.5.2--1.6.4.sql
  '';
  alignments = legacyVersions // {
    "1.4.1" = "1.4.2";
  };
  # Upstream keeps the SQL version at 1.6 across 1.6.x releases.
  alignPatchReleases = true;

  passthru = {
    hasBackgroundWorker = true;
    inherit legacyVersions;
    defaultSettings = {
      shared_preload_libraries = [ "pg_cron" ];
      "cron.database_name" = "postgres";
    };
  };

  meta = with lib; {
    description = "Run Cron jobs through PostgreSQL (multi-version compatible)";
    homepage = "https://github.com/citusdata/pg_cron";
    platforms = postgresql.meta.platforms;
    license = licenses.postgresql;
  };
}
