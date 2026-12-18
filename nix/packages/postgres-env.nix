{ self, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
      self',
      system,
      ...
    }:
    let
      pgrxDebugPaths =
        version:
        lib.concatMap (ext: lib.mapAttrsToList (_: drv: drv.debug) ext.perVersion) (
          lib.attrVals [
            "pg_graphql"
            "pg_jsonschema"
            "wrappers"
          ] self'.legacyPackages."psql_${version}".exts
        );

      debugPaths =
        version:
        lib.optionals pkgs.stdenv.isLinux [ self'.packages."postgresql_${version}_debug" ]
        ++ lib.optionals (pkgs.stdenv.isLinux && version != "orioledb-17") (pgrxDebugPaths version)
        ++ lib.optionals (pkgs.stdenv.isLinux && version == "orioledb-17") [
          self'.legacyPackages."psql_${version}".exts.orioledb.debug
          self'.packages."postgresql_${version}_src"
        ];

      makePostgresEnvDebug =
        version:
        (pkgs.symlinkJoin {
          name = "postgres-env-${version}-debug";
          paths = debugPaths version;
        }).overrideAttrs
          {
            allowSubstitutes = true;
            preferLocalBuild = false;
          };

      realisePostgresDebug =
        version:
        pkgs.writeShellApplication {
          name = "realise-postgres-debug";
          text = ''
            nix-store --realise ${builtins.unsafeDiscardStringContext (makePostgresEnvDebug version).outPath}
          '';
        };

      # Make a bundle of packages, as a single derivation, to be installed into the
      # postgres user's nix profile, during image provisioning or instance update.
      makePostgresEnv =
        version:
        pkgs.symlinkJoin {
          name = "postgres-env-${version}";
          paths = [
            self'.packages."psql_${version}/bin"
            self'.packages.pg_prove
            self'.packages.supabase-groonga
          ]
          ++ lib.optionals (pkgs.stdenv.isLinux && version != "15") [ self'.packages.gatekeeper ]
          ++ lib.optionals pkgs.stdenv.isLinux [ (realisePostgresDebug version) ]
          # The orioledb coredump processor reads symbols from the profile, so they must be installed.
          ++ lib.optionals (pkgs.stdenv.isLinux && version == "orioledb-17") [
            (makePostgresEnvDebug version)
          ];
        };

      makeNixStorePaths =
        version:
        pkgs.writeText "nix-store-paths-${version}.json" (
          builtins.toJSON (
            {
              inherit (self'.packages)
                supascan
                pgbouncer
                pg-backrest
                wal-g-2
                wal-g-3
                ;
              postgres-env = self'.packages."postgres-env-${version}";
              site-env = self'.packages."site-env-${version}";
            }
            # system-manager only supports Linux. These are applied in stage 2 of the
            # image build by ansible/tasks/setup-system-manager.yml.
            // lib.optionalAttrs pkgs.stdenv.isLinux {
              inherit (self'.packages) system-manager;
              system-config = self.systemConfigs.${system}.default;
            }
          )
        );
    in
    {
      packages = {
        postgres-env-15 = makePostgresEnv "15";
        postgres-env-17 = makePostgresEnv "17";
        postgres-env-orioledb-17 = makePostgresEnv "orioledb-17";
        postgres-env-15-debug = makePostgresEnvDebug "15";
        postgres-env-17-debug = makePostgresEnvDebug "17";
        postgres-env-orioledb-17-debug = makePostgresEnvDebug "orioledb-17";
        nix-store-paths-15 = makeNixStorePaths "15";
        nix-store-paths-17 = makeNixStorePaths "17";
        nix-store-paths-orioledb-17 = makeNixStorePaths "orioledb-17";
      };
    };
}
