{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "plan_filter";
in
mkMultiVersionExtension {
  inherit pname;

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "pgexperts";
        repo = "pg_plan_filter";
        inherit (versionData) rev hash;
      };

      installPhase = ''
        runHook preInstall

        mkdir -p $out/share/postgresql/extension

        # Install versioned library
        install -Dm755 ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        runHook postInstall
      '';

      meta = with lib; {
        description = "Filter PostgreSQL statements by execution plans";
        homepage = "https://github.com/pgexperts/${pname}";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
      };
    };

  installUpgradeScripts = ''
    cp *.sql $ext/
  '';

  passthru = {
    defaultSettings = {
      shared_preload_libraries = [ "plan_filter" ];
    };
    pgRegressTestName = "pg_plan_filter";
  };
}
