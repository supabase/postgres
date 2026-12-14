{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  callPackage,
  mkMultiVersionExtension,
}:
let
  pname = "index_advisor";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=index_advisor packageName=supabase/index_advisor extractVersion=^v(?<version>.+)$ depType=no-wait
  upstreamLatestVersion = "0.2.1";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "supabase";
        repo = pname;
        rev = "v${version}";
        inherit (versionData) hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Recommend indexes to improve query performance in PostgreSQL";
        homepage = "https://github.com/supabase/index_advisor";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };

  # index_advisor is only SQL.
  libraries = [ ];
  switchWrapper = false;

  installUpgradeScripts = ''
    cp *.sql $ext
  '';

  # index_advisor needs hypopg, so ship every hypopg version with it.
  # This keeps every version even in a latestOnly build, as before.
  extraPaths = [
    (callPackage ./hypopg.nix {
      inherit postgresql;
      mkMultiVersionExtension = mkMultiVersionExtension.override { latestOnly = false; };
    })
  ];
}
