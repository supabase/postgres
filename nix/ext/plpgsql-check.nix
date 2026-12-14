{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  postgresqlTestHook,
  mkMultiVersionExtension,
}:
let
  pname = "plpgsql_check";

  # Build function for individual versions
  build =
    version: hash: revision:
    stdenv.mkDerivation rec {
      inherit pname version;

      src = fetchFromGitHub {
        owner = "okbob";
        repo = "plpgsql_check";
        rev = "v${revision}";
        inherit hash;
      };

      # Fix build with gcc 15
      env.NIX_CFLAGS_COMPILE = "-std=gnu17";

      buildInputs = [ postgresql ];

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install shared library with version suffix
        mv ${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}-${version}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        mv ./${pname}--${version}.sql $out/share/postgresql/extension/${pname}--${version}.sql
      '';

      passthru.tests.extension = stdenv.mkDerivation {
        name = "plpgsql-check-test";
        dontUnpack = true;
        doCheck = true;
        buildInputs = [ postgresqlTestHook ];
        nativeCheckInputs = [ (postgresql.withPackages (ps: [ ps.plpgsql_check ])) ];
        postgresqlTestUserOptions = "LOGIN SUPERUSER";
        failureHook = "postgresqlStop";
        checkPhase = ''
          runHook preCheck
          psql -a -v ON_ERROR_STOP=1 -c "CREATE EXTENSION plpgsql_check;"
          runHook postCheck
        '';
        installPhase = "touch $out";
      };

      meta = with lib; {
        description = "Linter tool for language PL/pgSQL";
        homepage = "https://github.com/okbob/plpgsql_check";
        changelog = "https://github.com/okbob/plpgsql_check/releases/tag/v${version}";
        license = licenses.mit;
        inherit (postgresql.meta) platforms;
      };
    };
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=plpgsql_check packageName=okbob/plpgsql_check extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "2.8.11";

  build = version: versionData: build version versionData.hash versionData.revision;

  installUpgradeScripts = ''
    cp *.sql $ext
  '';

  # plpgsql_check ships without upgrade scripts, because each version is backward-compatible.
  # Add an empty one between consecutive versions.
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

  passthru = {
    hasBackgroundWorker = true;
    defaultSettings = {
      shared_preload_libraries = [
        "plpgsql"
        "plpgsql_check"
      ];
    };
  };
}
