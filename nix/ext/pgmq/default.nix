{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  mkMultiVersionExtension,
}:
let
  pname = "pgmq";
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pgmq packageName=pgmq/pgmq extractVersion=^v(?<version>.+)$
  upstreamLatestVersion = "1.5.1";

  build =
    version: versionData:
    stdenv.mkDerivation {
      inherit pname version;
      buildInputs = [ postgresql ];
      src = fetchFromGitHub {
        owner = "pgmq";
        repo = pname;
        rev = "v${version}";
        inherit (versionData) hash;
      };

      patches = map (p: ./. + "/${p}") (versionData.patches or [ ]);

      buildPhase = ''
        cd pgmq-extension
      '';

      installPhase = ''
        runHook preInstall

        mkdir -p $out/share/postgresql/extension

        # Create versioned sql install script
        cp sql/${pname}.sql $out/share/postgresql/extension/${pname}--${version}.sql

        # Create versioned control file with modified module path
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}'|" \
          ${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        runHook postInstall
      '';

      meta = with lib; {
        description = "A lightweight message queue. Like AWS SQS and RSMQ but on Postgres.";
        homepage = "https://github.com/tembo-io/pgmq";
        inherit (postgresql.meta) platforms;
        license = licenses.postgresql;
      };
    };

  # pgmq is only SQL.
  libraries = [ ];
  switchWrapper = false;

  # The 1.5.0 to 1.5.1 upgrade script misses a function that 1.5.1 installs.
  installUpgradeScripts = ''
    cd pgmq-extension
    cat >> sql/pgmq--1.5.0--1.5.1.sql <<EOF

    CREATE FUNCTION pgmq._extension_exists(extension_name TEXT)
    RETURNS BOOLEAN
    LANGUAGE SQL
    AS \$\$
    SELECT EXISTS (
        SELECT 1
        FROM pg_extension
        WHERE extname = extension_name
    )
    \$\$;
    EOF
    cp sql/*.sql $ext
  '';

  passthru.defaultSettings = {
    search_path = "\"$user\", public, auth, extensions";
  };
}
