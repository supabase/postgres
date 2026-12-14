{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  postgresqlTestHook,
  testers,
  mkMultiVersionExtension,
}:
let
  pname = "pg_repack";

  # Build function for individual versions
  build =
    version: hash:
    stdenv.mkDerivation (finalAttrs: {
      inherit pname version;

      buildInputs = postgresql.buildInputs ++ [ postgresql ];

      src = fetchFromGitHub {
        owner = "reorg";
        repo = "pg_repack";
        rev = "ver_${finalAttrs.version}";
        inherit hash;
      };

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension,bin}

        mv bin/${pname} $out/bin/${pname}-${version}

        # Install shared library with version suffix
        mv lib/${pname}${postgresql.dlSuffix} $out/lib/${pname}-${version}${postgresql.dlSuffix}

        # Create version-specific control file
        sed -e "/^default_version =/d" \
            -e "s|^module_pathname = .*|module_pathname = '\$libdir/${pname}-${version}'|" \
          lib/${pname}.control > $out/share/postgresql/extension/${pname}--${version}.control

        # Copy SQL install script
        cp lib/${pname}--${version}.sql $out/share/postgresql/extension
        #install -D bin/pg_repack -t $out/bin/
        #install -D lib/pg_repack${postgresql.dlSuffix} -t $out/lib/
        #install -D lib/{pg_repack--${finalAttrs.version}.sql,pg_repack.control} -t $out/share/postgresql/extension
      '';

      passthru.tests = {
        version = testers.testVersion { package = finalAttrs.finalPackage; };
        extension = stdenv.mkDerivation {
          name = "plpgsql-check-test";
          dontUnpack = true;
          doCheck = true;
          buildInputs = [ postgresqlTestHook ];
          nativeCheckInputs = [ (postgresql.withPackages (ps: [ ps.pg_repack ])) ];
          postgresqlTestUserOptions = "LOGIN SUPERUSER";
          failureHook = "postgresqlStop";
          checkPhase = ''
            runHook preCheck
            psql -a -v ON_ERROR_STOP=1 -c "CREATE EXTENSION pg_repack;"
            runHook postCheck
          '';
          installPhase = "touch $out";
        };
      };

      meta = with lib; {
        description = "Reorganize tables in PostgreSQL databases with minimal locks";
        longDescription = ''
          pg_repack is a PostgreSQL extension which lets you remove bloat from tables and indexes, and optionally restore
          the physical order of clustered indexes. Unlike CLUSTER and VACUUM FULL it works online, without holding an
          exclusive lock on the processed tables during processing. pg_repack is efficient to boot,
          with performance comparable to using CLUSTER directly.
        '';
        homepage = "https://github.com/reorg/pg_repack";
        license = licenses.bsd3;
        inherit (postgresql.meta) platforms;
        mainProgram = "pg_repack";
      };
    });
in
mkMultiVersionExtension {
  inherit pname;

  # renovate: datasource=github-tags depName=pg_repack packageName=reorg/pg_repack extractVersion=^ver_(?<version>.+)$
  upstreamLatestVersion = "1.5.2";

  build = version: versionData: build version versionData.hash;

  # Ship the pg_repack client too, linked to the latest version.
  extraPathsToLink = [ "/bin" ];
  postBuild =
    { latestVersion, ... }:
    ''
      ln -sfn ${pname}-${latestVersion} $out/bin/${pname}
    '';
}
