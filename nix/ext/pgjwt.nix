{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  unstableGitUpdater,
  mkMultiVersionExtension,
}:
let
  pname = "pgjwt";
in
mkMultiVersionExtension {
  inherit pname;

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;

      src = fetchFromGitHub {
        owner = "michelp";
        repo = "pgjwt";
        rev = versionData.revision;
        inherit (versionData) hash;
      };

      dontBuild = true;
      installPhase = ''
        mkdir -p $out/share/postgresql/extension

        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control
      '';

      passthru.updateScript = unstableGitUpdater { };

      meta = with lib; {
        description = "PostgreSQL implementation of JSON Web Tokens";
        longDescription = ''
          sign() and verify() functions to create and verify JSON Web Tokens.
        '';
        license = licenses.mit;
        platforms = postgresql.meta.platforms;
      };
    };

  # pgjwt is only SQL.
  libraries = [ ];
  switchWrapper = false;

  installUpgradeScripts = ''
    cp *.sql $ext
  '';
}
