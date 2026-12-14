{
  self',
  pkgs,
  supportedPostgresVersions,
  orioledb-postgres-src,
}:
let
  # Creates Postgres packages for a specific flavor (standard or orioledb)
  mkPostgresqlPackages =
    {
      namePrefix,
      supportedVersions,
      isOrioleDB,
    }:
    pkgs.lib.mapAttrs' (
      version: config:
      pkgs.lib.nameValuePair "${namePrefix}${version}" (
        pkgs.callPackage ./generic.nix {
          inherit isOrioleDB orioledb-postgres-src;
          inherit (config) version hash;
          self = pkgs;
        }
      )
    ) supportedVersions;

  # Define Postgres flavors with their configuration
  postgresFlavors = [
    {
      namePrefix = "postgresql_";
      versions = supportedPostgresVersions.postgres;
      isOrioleDB = false;
    }
    {
      namePrefix = "postgresql_orioledb-";
      versions = supportedPostgresVersions.orioledb;
      isOrioleDB = true;
    }
  ];

  # Generate packages for all flavors
  mkAllPackages =
    flavors:
    pkgs.lib.foldl' (
      acc: flavor:
      acc
      // (mkPostgresqlPackages {
        inherit (flavor) namePrefix isOrioleDB;
        supportedVersions = flavor.versions;
      })
    ) { } flavors;

  # Generate source packages dynamically from supported versions
  mkSourcePackages =
    flavors:
    pkgs.lib.foldl' (
      acc: flavor:
      acc
      // (pkgs.lib.mapAttrs' (
        version: _:
        pkgs.lib.nameValuePair "${flavor.namePrefix}${version}_src" (
          pkgs.callPackage ./src.nix { postgresql = self'.packages."${flavor.namePrefix}${version}"; }
        )
      ) flavor.versions)
    ) { } flavors;

  # Generate debug packages dynamically from supported versions (Linux only)
  mkDebugPackages =
    flavors:
    pkgs.lib.foldl' (
      acc: flavor:
      acc
      // (pkgs.lib.mapAttrs' (
        version: _:
        pkgs.lib.nameValuePair "${flavor.namePrefix}${version}_debug" (
          self'.packages."${flavor.namePrefix}${version}".debug
        )
      ) flavor.versions)
    ) { } flavors;
in
# Combine all PostgreSQL packages: runtime packages + source packages + debug packages
(mkAllPackages postgresFlavors)
// (mkSourcePackages postgresFlavors)
// pkgs.lib.optionalAttrs (pkgs.stdenv.isLinux) (mkDebugPackages postgresFlavors)
