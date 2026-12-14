{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "pg_stat_monitor";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pg_stat_monitor packageName=percona/pg_stat_monitor
  upstreamLatestVersion = "2.1.0";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "percona";
        repo = pname;
        rev = "refs/tags/${versionData.revision}";
        inherit (versionData) hash;
      };

      makeFlags = [ "USE_PGXS=1" ];

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}-${version}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        # Older releases keep their install script as a template.
        # Newer ones ship it as plain SQL, which the upgrade scripts include.
        if [[ -f ${pname}--${version}.sql.in ]]; then
          mv ${pname}--${version}.sql.in $out/share/postgresql/extension/${pname}--${version}.sql
        fi
      '';

      meta = with lib; {
        description = "Query Performance Monitoring Tool for PostgreSQL";
        homepage = "https://github.com/percona/${pname}";
        license = licenses.postgresql;
        broken = lib.versionOlder postgresql.version "15";
        inherit (postgresql.meta) platforms;
      };
    };

  installUpgradeScripts = ''
    cp *.sql $ext
  '';
}
