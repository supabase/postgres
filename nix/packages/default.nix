{ self, inputs, ... }:
{
  imports = [
    ./extension-catalog.nix
    ./images.nix
    ./postgres-env.nix
    ./postgres.nix
    ./site-env.nix
  ];
  perSystem =
    {
      inputs',
      lib,
      pkgs,
      self',
      ...
    }:
    let
      activeVersion = "15";
      # Function to create the pg_regress package
      makePgRegress =
        version:
        let
          postgresqlPackage = self'.packages."postgresql_${version}";
        in
        pkgs.callPackage ../ext/pg_regress.nix { postgresql = postgresqlPackage; };
      # Function to create the pg_isolation_regress package
      makePgIsolationRegress =
        version:
        let
          postgresqlPackage = self'.packages."postgresql_${version}";
        in
        pkgs.callPackage ../ext/pg_isolation_regress.nix { postgresql = postgresqlPackage; };
      pgsqlSuperuser = "supabase_admin";
      supascan-pkgs = pkgs.callPackage ./supascan.nix {
        inherit (pkgs) lib;
        inherit inputs;
      };
      pg-startup-profiler-pkgs = pkgs.callPackage ./pg-startup-profiler.nix {
        inherit (pkgs) lib;
      };
      pkgs-lib = pkgs.callPackage ./lib.nix {
        psql_15 = self'.packages."psql_15/bin";
        psql_17 = self'.packages."psql_17/bin";
        psql_orioledb-17 = self'.packages."psql_orioledb-17/bin";
        inherit (self'.packages) supabase-groonga;
        inherit (self.supabase) defaults;
      };
      # one port each so the schema checks can also run side by side outside the linux sandbox
      schemaPorts = {
        "15" = "5550";
        "17" = "5551";
        "orioledb-17" = "5552";
      };
      makeSchemaDump =
        version:
        pkgs.callPackage ./schema-dump {
          inherit (self.supabase) defaults;
          inherit version;
          port = schemaPorts.${version};
          postgresql = self'.packages."psql_${version}/bin";
          startServer = pkgs-lib.makePostgresDevSetup {
            inherit pkgs;
            name = "start-postgres-server-schema-${version}";
            pgroonga = self'.legacyPackages."psql_${version}".exts.pgroonga;
            extraSubstitutions = {
              PGSODIUM_GETKEY = "${self'.packages.getkey-script}/bin/pgsodium-getkey";
              PGSQL_DEFAULT_PORT = schemaPorts.${version};
            };
          };
        };
      makeSchemaCheck =
        version:
        pkgs.callPackage ./schema-check {
          inherit version;
          schemaDump = self'.packages."schema-dump-${version}";
        };
      mkSbom = pkgs.callPackage ./docker-image-sbom.nix { };
      sourceRev = self.rev or self.dirtyRev or "unknown";
      nixpkgsRev = inputs.nixpkgs.rev or "unknown";
    in
    {
      packages = (
        {
          cleanup-ami = pkgs.callPackage ./cleanup-ami.nix { };
          getkey-script = pkgs.callPackage ./getkey-script { };
          dbmate-tool = pkgs.callPackage ./dbmate-tool { };
          docker-image-inputs = pkgs.callPackage ./docker-image-inputs.nix {
            psql_15 = self'.packages."psql_15/bin";
            psql_17 = self'.packages."psql_17/bin";
            psql_orioledb-17 = self'.packages."psql_orioledb-17/bin";
            psql_17_slim = self'.packages."psql_17_slim/bin";
            psql_orioledb-17_slim = self'.packages."psql_orioledb-17_slim/bin";
            supabase-groonga = self'.packages.supabase-groonga;
          };
          docs = pkgs.callPackage ./docs.nix { };
          pgbouncer = pkgs.callPackage ../pgbouncer.nix { };
          github-matrix = pkgs.callPackage ./github-matrix {
            nix-eval-jobs = inputs'.nix-eval-jobs.packages.default;
          };
          gatekeeper = pkgs.callPackage ./gatekeeper.nix { inherit inputs pkgs; };
          supabase-groonga = pkgs.callPackage ../ext/pgroonga/groonga.nix {
            inherit (self'.packages) mecab-naist-jdic;
          };
          http-mock-server = pkgs.callPackage ./http-mock-server.nix { };
          image-size-analyzer = pkgs.callPackage ./image-size-analyzer.nix { };
          local-infra-bootstrap = pkgs.callPackage ./local-infra-bootstrap.nix { };
          mecab-naist-jdic = pkgs.callPackage ./mecab-naist-jdic.nix { };
          migrate-tool = pkgs.callPackage ./migrate-tool.nix { psql_15 = self'.packages."psql_15/bin"; };
          overlayfs-on-package = pkgs.callPackage ./overlayfs-on-package.nix { };
          packer = pkgs.callPackage ./packer.nix { inherit inputs; };
          pg-activity = inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.pg_activity;
          pg-backrest = pkgs.callPackage ./pg-backrest.nix { };
          pgctld = pkgs.callPackage ./pgctld.nix { };
          pg-restore = pkgs.callPackage ./pg-restore.nix { psql_15 = self'.packages."psql_15/bin"; };
          pg_prove = pkgs.perlPackages.TAPParserSourceHandlerpgTAP;
          pg_regress = makePgRegress activeVersion;
          pg_isolation_regress = makePgIsolationRegress activeVersion;
          run-testinfra = pkgs.callPackage ./run-testinfra.nix { };
          schema-check-15 = makeSchemaCheck "15";
          schema-check-17 = makeSchemaCheck "17";
          schema-check-orioledb-17 = makeSchemaCheck "orioledb-17";
          schema-dump-15 = makeSchemaDump "15";
          schema-dump-17 = makeSchemaDump "17";
          schema-dump-orioledb-17 = makeSchemaDump "orioledb-17";
          show-commands = pkgs.callPackage ./show-commands.nix { };
          start-client = pkgs.callPackage ./start-client.nix {
            psql_15 = self'.packages."psql_15/bin";
            psql_17 = self'.packages."psql_17/bin";
            psql_orioledb-17 = self'.packages."psql_orioledb-17/bin";
            inherit (self.supabase) defaults;
          };
          start-replica = pkgs.callPackage ./start-replica.nix {
            psql_15 = self'.packages."psql_15/bin";
            inherit pgsqlSuperuser;
          };
          start-server = pkgs-lib.makePostgresDevSetup {
            inherit pkgs;
            name = "start-postgres-server";
            pgroonga = self'.legacyPackages."psql_${activeVersion}".exts.pgroonga;
          };
          switch-ext-version = pkgs.callPackage ./switch-ext-version.nix {
            inherit (self'.packages) overlayfs-on-package;
          };
          sync-exts-versions = pkgs.callPackage ./sync-exts-versions.nix { inherit (inputs') nix-editor; };
          trigger-nix-build = pkgs.callPackage ./trigger-nix-build.nix { };
          versions = pkgs.callPackage ./versions.nix {
            inherit (self.supabase) supportedPostgresVersions;
            extsByFlavor = lib.genAttrs [ "15" "17" "orioledb-17" ] (
              major: self'.legacyPackages."psql_${major}".exts
            );
          };
          supabase-cli = pkgs.callPackage ./supabase-cli.nix { };
          docker-image-test = pkgs.callPackage ./docker-image-test.nix {
            psql_15 = self'.packages."psql_15/bin";
            psql_17 = self'.packages."psql_17/bin";
            psql_orioledb-17 = self'.packages."psql_orioledb-17/bin";
            inherit (self'.packages) pg_regress supascan;
          };
          cli-smoke-test = pkgs.callPackage ./cli-smoke-test.nix {
            inherit (self'.packages) supabase-cli;
            inherit (pkgs) yq;
            postgresql_15 = self'.packages."postgresql_15";
          };
          inherit (pkgs.callPackage ./wal-g.nix { }) wal-g-2 wal-g-3;
          inherit (supascan-pkgs) goss supascan supascan-specs;
          inherit (pg-startup-profiler-pkgs) pg-startup-profiler;
        }
        // lib.optionalAttrs pkgs.stdenv.isLinux (
          let
            common = pkgs.callPackage ./docker-image-common.nix { };
            mkImages =
              prefix: file: versions: extraArgs:
              lib.genAttrs (map (v: "${prefix}${v}") versions) (
                name:
                let
                  version = lib.removePrefix prefix name;
                in
                pkgs.callPackage file (
                  {
                    inherit
                      common
                      version
                      mkSbom
                      sourceRev
                      nixpkgsRev
                      ;
                    inherit (self'.packages) supabase-groonga;
                  }
                  // extraArgs version
                )
              );
            # same image plus the debug tools layer, exposed as <name>-debug
            withDebug =
              images:
              images
              // lib.mapAttrs' (n: img: lib.nameValuePair "${n}-debug" (img.override { debug = true; })) images;
          in
          withDebug (
            mkImages "docker-image-nix-" ./docker-image-nix.nix
              [
                "15"
                "17"
                "orioledb-17"
              ]
              (version: {
                psql = self'.packages."psql_${version}/bin";
              })
            //
              mkImages "docker-image-nix-multigres-" ./docker-image-nix-multigres.nix
                [
                  "17"
                  "orioledb-17"
                ]
                (version: {
                  psql = self'.packages."psql_${version}_slim/bin";
                  inherit (self'.packages) pg-backrest pg-activity pgctld;
                })
          )
        )
        // lib.optionalAttrs pkgs.stdenv.isDarwin {
          setup-darwin-linux-builder = pkgs.callPackage ./setup-darwin-linux-builder.nix {
            inherit inputs self;
          };
          verify-darwin-linux-builder = pkgs.callPackage ./verify-darwin-linux-builder.nix { };
        }
        // lib.filterAttrs (n: _v: n != "override" && n != "overrideAttrs" && n != "overrideDerivation") (
          pkgs.callPackage ../postgresql/default.nix {
            inherit self';
            inherit (self.supabase) supportedPostgresVersions;
          }
        )
      );
    };
}
