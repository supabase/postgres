{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "safeupdate";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=safeupdate packageName=eradman/pg-safeupdate
  upstreamLatestVersion = "1.4";

  build =
    version: versionData:
    stdenv.mkDerivation rec {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "eradman";
        repo = "pg-safeupdate";
        rev = version;
        inherit (versionData) hash;
      };

      installPhase = ''
        runHook preInstall

        mkdir -p $out/share/postgresql/extension

        # Install versioned library
        install -Dm755 ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        runHook postInstall
      '';

      meta = with lib; {
        description = "A simple extension to PostgreSQL that requires criteria for UPDATE and DELETE";
        homepage = "https://github.com/eradman/pg-safeupdate";
        changelog = "https://github.com/eradman/pg-safeupdate/raw/${src.rev}/NEWS";
        platforms = postgresql.meta.platforms;
        license = licenses.postgresql;
        broken = versionOlder postgresql.version "14";
      };
    };

  passthru = {
    defaultSettings = {
      shared_preload_libraries = [ "safeupdate" ];
    };
    pgRegressTestName = "pg-safeupdate";
  };
}
