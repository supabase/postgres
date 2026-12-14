{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "hypopg";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=hypopg packageName=HypoPG/hypopg
  upstreamLatestVersion = "1.4.1";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "HypoPG";
        repo = pname;
        rev = "refs/tags/${version}";
        inherit (versionData) hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Hypothetical Indexes for PostgreSQL";
        homepage = "https://github.com/HypoPG/${pname}";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };

  installUpgradeScripts = ''
    cp *.sql $ext
  '';
}
