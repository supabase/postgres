{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "pg_hashids";
in
mkMultiVersionExtension {
  inherit pname;

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      buildInputs = [ postgresql ];

      src = fetchFromGitHub {
        owner = "iCyberon";
        repo = pname;
        rev = versionData.revision or version;
        inherit (versionData) hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        if test -f ${pname}--${version}.sql; then
          cp ${pname}--${version}.sql $out/share/postgresql/extension
        fi

        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      meta = with lib; {
        description = "Generate short unique IDs in PostgreSQL";
        homepage = "https://github.com/iCyberon/pg_hashids";
        license = licenses.postgresql;
        inherit (postgresql.meta) platforms;
      };
    };

  # Anything after 1.2.1 is unreleased, so the latest version ships upstream's 1.3 SQL under its own name.
  installUpgradeScripts =
    { latestVersion, ... }:
    ''
      cp *.sql $ext
      cp pg_hashids--1.3.sql $ext/pg_hashids--${latestVersion}.sql
      cp pg_hashids--1.2.1--1.3.sql $ext/pg_hashids--1.2.1--${latestVersion}.sql
    '';
}
