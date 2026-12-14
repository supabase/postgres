{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "pg_partman";
  libName = "pg_partman_bgw";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pg_partman packageName=pgpartman/pg_partman extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "5.3.1";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "pgpartman";
        repo = pname;
        rev = "refs/tags/v${version}";
        inherit (versionData) hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install versioned library
        install -Dm755 src/${libName}${postgresql.dlSuffix} $out/lib/${libName}-${version}${postgresql.dlSuffix}

        # make builds this version's install script from the files in sql/
        cp sql/${pname}--${version}.sql $out/share/postgresql/extension

        # Create versioned control file with modified module path
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Partition management extension for PostgreSQL";
        homepage = "https://github.com/pgpartman/pg_partman";
        changelog = "https://github.com/pgpartman/pg_partman/blob/v${version}/CHANGELOG.md";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };

  libraries = [ libName ];
  switchWrapperArgs = ''--prefix LIB_NAME : "${libName}"'';

  installUpgradeScripts = ''
    cp -r sql/* $ext/
    cp updates/* $ext/
  '';

  passthru = {
    inherit libName;
    pname = "${pname}-all";
    hasBackgroundWorker = true;
    defaultSchema = "partman";
    defaultSettings = {
      shared_preload_libraries = [ libName ];
    };
  };
}
