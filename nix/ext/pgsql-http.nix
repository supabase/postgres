{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  curl,
  mkMultiVersionExtension,
}:
let
  pname = "http";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=http packageName=pramsey/pgsql-http extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "1.6.1";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;
      # Use major.minor version for filenames (e.g., 1.5 instead of 1.5.0)
      fileVersion = lib.versions.majorMinor version;

      buildInputs = [
        curl
        postgresql
      ];

      src = fetchFromGitHub {
        owner = "pramsey";
        repo = "pgsql-http";
        rev = "refs/tags/v${version}";
        inherit (versionData) hash;
      };

      installPhase = ''
        runHook preInstall

        mkdir -p $out/{lib,share/postgresql/extension}

        # Install versioned library (single dash for switch-ext-version compatibility)
        install -Dm755 ${pname}${postgresql.dlSuffix} $out/lib/${pname}-$fileVersion${postgresql.dlSuffix}

        cp ${pname}--$fileVersion.sql $out/share/postgresql/extension/${pname}--$fileVersion.sql

        # Create versioned control file with modified module path
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--$fileVersion.control

        runHook postInstall
      '';

      meta = with lib; {
        description = "HTTP client for Postgres";
        homepage = "https://github.com/pramsey/${pname}";
        inherit (postgresql.meta) platforms;
        license = licenses.postgresql;
      };
    };

  # The SQL version, and the file names, use major.minor only.
  extVersion = lib.versions.majorMinor;

  installUpgradeScripts = ''
    cp *.sql $ext
  '';
}
