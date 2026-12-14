{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  libsodium,
  mkMultiVersionExtension,
}:
let
  pname = "pgsodium";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pgsodium packageName=michelp/pgsodium extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "3.1.8";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [
        libsodium
        postgresql
      ];

      src = fetchFromGitHub {
        owner = "michelp";
        repo = pname;
        rev = "refs/tags/v${version}";
        inherit (versionData) hash;
      };

      patches = map (p: ./patches + "/${p}") (versionData.patches or [ ]);

      installPhase = ''
        runHook preInstall

        mkdir -p $out/{lib,share/postgresql/extension}

        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        runHook postInstall
      '';

      meta = with lib; {
        description = "Modern cryptography for PostgreSQL";
        homepage = "https://github.com/michelp/${pname}";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };

  installUpgradeScripts = ''
    # sql/pgsodium--3.1.5--3.1.6.sql isn't a proper upgrade sql file
    cp sql/pgsodium--3.1.4--3.1.5.sql sql/pgsodium--3.1.5--3.1.6.sql
    cp sql/*.sql $ext
  '';
}
