{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "rum";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=rum packageName=postgrespro/rum
  upstreamLatestVersion = "1.3.14";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      src = fetchFromGitHub {
        owner = "postgrespro";
        repo = "rum";
        rev = versionData.revision;
        inherit (versionData) hash;
      };

      buildInputs = [ postgresql ];

      makeFlags = [ "USE_PGXS=1" ];

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}-${version}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Full text search index method for PostgreSQL";
        homepage = "https://github.com/postgrespro/rum";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };

  installUpgradeScripts = ''
    cp *.sql $ext
  '';
}
