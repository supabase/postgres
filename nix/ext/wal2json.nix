{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "wal2json";
in
mkMultiVersionExtension {
  inherit pname;

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit version pname;

      src = fetchFromGitHub {
        owner = "eulerto";
        repo = "wal2json";
        rev = "wal2json_${builtins.replaceStrings [ "." ] [ "_" ] version}";
        inherit (versionData) hash;
      };

      buildInputs = [ postgresql ];

      makeFlags = [ "USE_PGXS=1" ];

      installPhase = ''
        runHook preInstall

        mkdir -p $out/share/postgresql/extension

        # Install versioned library
        install -Dm755 ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        touch $out/share/postgresql/extension/${pname}--${version}.control
        touch $out/share/postgresql/extension/${pname}--${version}.sql

        runHook postInstall
      '';

      meta = with lib; {
        description = "PostgreSQL JSON output plugin for changeset extraction";
        homepage = "https://github.com/eulerto/wal2json";
        changelog = "https://github.com/eulerto/wal2json/releases/";
        platforms = postgresql.meta.platforms;
        license = licenses.bsd3;
      };
    };

  installUpgradeScripts = ''
    cp sql/*.sql $ext/
  '';

  # Add an empty upgrade script between consecutive versions.
  postBuild =
    { versions, ... }:
    ''
      previous_version=""
      for ver in ${lib.concatStringsSep " " versions}; do
        if [[ -n "$previous_version" ]]; then
          touch $ext/${pname}--''${previous_version}--''${ver}.sql
        fi
        previous_version=$ver
      done
    '';

  passthru.defaultSettings = {
    wal_level = "logical";
    # PG 15.19 / 17.11+ only load output plugins named here (CVE-2026-6471);
    output_plugin_libraries = "pgoutput, test_decoding, wal2json";
  };
}
