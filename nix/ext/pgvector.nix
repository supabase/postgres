{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "vector";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=vector packageName=pgvector/pgvector extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "0.8.2";

  build =
    version: versionData:
    stdenv.mkDerivation rec {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "pgvector";
        repo = "pgvector";
        rev = "refs/tags/v${version}";
        inherit (versionData) hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        # Copy SQL file to install the specific version
        cp sql/${pname}.sql $out/share/postgresql/extension/${pname}--${version}.sql

        runHook postInstall
      '';

      meta = with lib; {
        description = "Open-source vector similarity search for Postgres";
        homepage = "https://github.com/${src.owner}/${src.repo}";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };

  installUpgradeScripts = ''
    cp sql/*.sql $ext
  '';

  passthru.pgRegressTestName = "pgvector";
}
