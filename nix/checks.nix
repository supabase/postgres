{ self, inputs, ... }:
{
  perSystem =
    {
      self',
      pkgs,
      lib,
      ...
    }:
    let
      pkgs-lib = pkgs.callPackage ./packages/lib.nix {
        psql_15 = self'.packages."psql_15/bin";
        psql_17 = self'.packages."psql_17/bin";
        psql_orioledb-17 = self'.packages."psql_orioledb-17/bin";
        inherit (self'.packages) supabase-groonga;
        inherit (self.supabase) defaults;
      };
      bashlog = pkgs.fetchFromGitHub {
        owner = "Zordrak";
        repo = "bashlog";
        rev = "74833c9ea547d9d6d3707e316055a3233da59cee";
        hash = "sha256-g9/caZTQaOSrVrNyUMe+0xLXPJYNnIj0H9oKfHYL7V8=";
      };

      inherit (self'.packages) getkey-script;

      collation = import ./tests/collation { inherit pkgs; };
      reference =
        assert lib.assertMsg (
          inputs.nixpkgs-glibc-reference.narHash == "sha256-3xDI4xtzovwqE/eAxCwmXxUqBg6Yoam2L1u0IwRNhW4="
        ) "nixpkgs-glibc-reference must not change. It is the collation reference.";
        import inputs.nixpkgs-glibc-reference { inherit (pkgs.stdenv.hostPlatform) system; };
    in
    {
      checks =
        let
          # Build one check script for one PostgreSQL package and one test suite.
          # Each check starts its own server, so suites don't share state and Nix can cache each one on its own.
          # The suites are: regress, isolation, migrations, smoke and prime.
          makeCheckHarness =
            pgpkg: suite:
            let
              isOrioleDB = lib.strings.hasPrefix "orioledb-" pgpkg.version;
              pg_prove = pkgs.perlPackages.TAPParserSourceHandlerpgTAP;
              inherit (self'.packages) pg_regress pg_isolation_regress;
              pgroonga = self'.legacyPackages."psql_${pgpkg.version}".exts.pgroonga;

              # The server setup picks binaries by major version.
              # Point that version at pgpkg, so the _slim checks run the slim build.
              bindirKey =
                if isOrioleDB then
                  "PSQLORIOLEDB17_BINDIR"
                else if pgpkg.version == "17" then
                  "PSQL17_BINDIR"
                else
                  "PSQL15_BINDIR";

              # This setup closely matches our AMI: same configuration files and migrations.
              start-postgres-server-bin = pkgs-lib.makePostgresDevSetup {
                inherit pkgs pgroonga;
                name = "start-postgres-server-test";
                extraSubstitutions = {
                  PGSODIUM_GETKEY = "${getkey-script}/bin/pgsodium-getkey";
                  ${bindirKey} = "${pgpkg}";
                };
              };

              # Tests to skip for OrioleDB.
              orioleDBSkipTests = [
                "index_advisor" # index_advisor doesn't support OrioleDB tables

                # OrioleDB still uses PostgreSQL 17.11.
                # drop these skips when it includes the 17.12 fixes.
                "alter_column_type_rowtype_deps"
                "bpchar_btree_dedup"
                "cast_function_execute_privilege"
                "drop_owned_rls_policy"
                "function_def_target_alias"
                "jsonpath_gin_lookup"
                "partition_prune_range"
                "to_char_v_overflow"
                "upsert_rls_conflict_where"
                "upsert_view_visibility"
              ];

              # The tests to run on this version, sorted.
              # A z_<version>_<name> file runs only on its version.
              # On OrioleDB, z_orioledb-17_<name> replaces the common <name> test.
              testList =
                let
                  prefix = "z_${pgpkg.version}_";
                  names = map (lib.removeSuffix ".sql") (
                    lib.filter (lib.hasSuffix ".sql") (builtins.attrNames (builtins.readDir ./tests/sql))
                  );
                  orioleDBReplaced = map (lib.removePrefix prefix) (lib.filter (lib.hasPrefix prefix) names);
                  runs =
                    name:
                    if lib.hasPrefix "z_" name then
                      lib.hasPrefix prefix name
                    else
                      !(isOrioleDB && (lib.elem name orioleDBSkipTests || lib.elem name orioleDBReplaced));
                in
                lib.filter runs names;

              # Some tests list what every extension exposes: its SQL interface, or its security definer functions.
              # They need every extension installed, so they run in the prime check, after the prime files load, instead of in regress.
              isPrimeTest = t: lib.hasSuffix "_ext_interface" t || t == "security";
              testsBySuite = lib.partition isPrimeTest testList;
              primeTests = testsBySuite.right;
              sortedTestList = testsBySuite.wrong;

              # Only the files pg_regress reads, so a change to another suite does not rerun this one.
              regressInputs = lib.fileset.toSource {
                root = ./tests;
                fileset = lib.fileset.unions [
                  ./tests/sql
                  ./tests/expected
                ];
              };

              # The roles, grants and event triggers an extension adds show up in roles and evtrigs.
              # The regress check runs them on a new project, which has no extensions yet.
              # The prime check runs them again with every extension installed.
              # Their prime output is in tests/expected-prime/<version>/, because the extensions differ per version.
              primeListingTests = lib.filter (
                t:
                lib.elem (lib.removePrefix "z_${pgpkg.version}_" t) [
                  "roles"
                  "evtrigs"
                ]
              ) sortedTestList;
              primeRunList = primeTests ++ primeListingTests;

              # pg_regress wants sql/<name>.sql and expected/<name>.out in one directory.
              # The listing tests reuse the regress SQL but have their own expected output.
              primeTestInputs = pkgs.runCommand "prime-test-inputs" { } ''
                mkdir -p $out/sql $out/expected
                ${lib.concatMapStrings (t: ''
                  cp ${./tests/sql + "/${t}.sql"} $out/sql/${t}.sql
                  cp ${./tests/expected + "/${t}.out"} $out/expected/${t}.out
                '') primeTests}
                ${lib.concatMapStrings (t: ''
                  cp ${./tests/sql + "/${t}.sql"} $out/sql/${t}.sql
                  cp ${./tests/expected-prime + "/${pgpkg.version}/${t}.out"} $out/expected/${t}.out
                '') primeListingTests}
              '';

              # Concurrency/isolation specs run via pg_isolation_regress (the stock
              # PostgreSQL isolation tester). Specs live in tests/isolation/specs/,
              # expected output in tests/isolation/expected/. Add new spec names here.
              isolationSpecList = [
                "merge_serialization"
              ];

              psqlAdmin = "psql -p \"$PGPORT\" -h localhost --no-password --username=supabase_admin -d postgres";

              # Start the HTTP mock server for the http and pg_net tests, and save its address in the test_config table.
              startHttpMock = ''
                export HTTP_MOCK_PORT_FILE="$BUILD_TMP/http-mock-port"

                log info "Starting HTTP mock server (will find free port)..."
                # Start python directly, not through log_cmd, so $! is the server's PID and the exit handler can stop it.
                # Log the command the way log_cmd does.
                log debug "Executing: ${pkgs.python3}/bin/python3 ${./tests/http-mock-server.py}"
                echo "\$ ${pkgs.python3}/bin/python3 ${./tests/http-mock-server.py}" >> debug.log
                ${pkgs.python3}/bin/python3 ${./tests/http-mock-server.py} >> debug.log 2>&1 &
                HTTP_MOCK_PID=$!

                # Wait for server to start and write port file
                for _ in {1..10}; do
                  if [ -f "$HTTP_MOCK_PORT_FILE" ]; then
                    HTTP_MOCK_PORT=$(cat "$HTTP_MOCK_PORT_FILE")
                    log info "HTTP mock server started on port $HTTP_MOCK_PORT"
                    break
                  fi
                  sleep 1
                done

                if [ ! -f "$HTTP_MOCK_PORT_FILE" ]; then
                  log error "Failed to start HTTP mock server"
                  exit 1
                fi
                export HTTP_MOCK_PORT

                log info "Creating test_config table"
                log_cmd ${psqlAdmin} -v ON_ERROR_STOP=1 -c "
                  CREATE TABLE IF NOT EXISTS test_config (key TEXT PRIMARY KEY, value TEXT);
                  INSERT INTO test_config (key, value) VALUES ('http_mock_port', '$HTTP_MOCK_PORT')
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                  INSERT INTO test_config (key, value) VALUES ('http_mock_host', 'localhost')
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                "
              '';

              # The setup and test run for each suite.
              suites = {
                # These specs target core/heap and contrib concurrency behaviour.
                # OrioleDB has no isolation check; see runs below.
                isolation = ''
                  log info "Running pg_isolation_regress tests (${builtins.toString (builtins.length isolationSpecList)} specs)"
                  mkdir -p "$out/isolation_output"
                  if ! log_cmd pg_isolation_regress \
                    --use-existing \
                    --dbname=postgres \
                    --inputdir=${./tests/isolation} \
                    --outputdir="$out/isolation_output" \
                    --host=localhost \
                    --port="$PGPORT" \
                    --user=supabase_admin \
                    ${builtins.concatStringsSep " " isolationSpecList} 2>&1; then
                    log error "pg_isolation_regress tests failed"
                    cat "$out/isolation_output/output_iso/regression.diffs" 2>/dev/null || cat "$out/isolation_output/regression.diffs" 2>/dev/null || true
                    exit 1
                  fi
                  log info "pg_isolation_regress tests completed successfully"
                '';

                migrations = ''
                  log info "Running migrations tests"
                  if ! log_cmd pg_prove -p "$PGPORT" -U supabase_admin -h localhost -d postgres -v ${../migrations/tests}/test.sql; then
                    log error "Migrations tests failed"
                    exit 1
                  fi
                  log info "Migrations tests completed successfully"
                '';

                # Fails if any extension in the prime files does not install.
                # prime.sql runs as postgres, so privileged extensions go through supautils.
                prime = ''
                  log info "Loading prime SQL file as postgres"
                  if ! log_cmd psql -p "$PGPORT" -h localhost --no-password --username=postgres -d postgres -v ON_ERROR_STOP=1 -Xf ${./tests/prime.sql}; then
                    log error "Error executing prime SQL file"
                    exit 1
                  fi
                  log info "Loading prime-superuser SQL file as supabase_admin"
                  if ! log_cmd ${psqlAdmin} -v ON_ERROR_STOP=1 -Xf ${./tests/prime-superuser.sql}; then
                    log error "Error executing prime-superuser SQL file"
                    exit 1
                  fi

                  mkdir -p "$out/regression_output"
                  log info "Running tests that need every extension (${builtins.toString (builtins.length primeRunList)} tests)"
                  if ! log_cmd pg_regress \
                    --use-existing \
                    --dbname=postgres \
                    --inputdir=${primeTestInputs} \
                    --outputdir="$out/regression_output" \
                    --host=localhost \
                    --port="$PGPORT" \
                    --user=supabase_admin \
                    ${builtins.concatStringsSep " " primeRunList} 2>&1; then
                    log error "Tests that need every extension failed"
                    cat "$out/regression_output/regression.diffs"
                    exit 1
                  fi
                  log info "Tests that need every extension completed successfully"
                '';

                # regress and smoke start from the state a new hosted project has.
                # Each test creates the extensions it uses and drops them at the end.
                regress = ''
                  ${startHttpMock}

                  mkdir -p "$out/regression_output"
                  log info "Running pg_regress tests (${builtins.toString (builtins.length sortedTestList)} tests)"
                  if ! log_cmd pg_regress \
                    --use-existing \
                    --dbname=postgres \
                    --inputdir=${regressInputs} \
                    --outputdir="$out/regression_output" \
                    --host=localhost \
                    --port="$PGPORT" \
                    --user=supabase_admin \
                    ${builtins.concatStringsSep " " sortedTestList} 2>&1; then
                    log error "pg_regress tests failed"
                    cat "$out/regression_output/regression.diffs"
                    exit 1
                  fi
                  log info "pg_regress tests completed successfully"
                '';

                smoke = ''
                  ${startHttpMock}

                  log info "Running smoke tests"
                  if ! log_cmd pg_prove -p "$PGPORT" -U supabase_admin -h localhost -d postgres -v ${./tests/smoke}/*.sql; then
                    log error "Smoke tests failed"
                    exit 1
                  fi
                  log info "Smoke tests completed successfully"
                '';
              };
            in
            pkgs.writeShellApplication rec {
              name = "postgres-${pgpkg.version}-${suite}-check";
              runtimeInputs = with pkgs; [
                bash
                coreutils
                getkey-script
                netcat
                perl
                pg_isolation_regress
                pg_prove
                pg_regress
                pgpkg
                procps
                python3
                start-postgres-server-bin
                which
              ];

              text = ''
                #shellcheck disable=SC1091
                source ${bashlog}/log.sh
                #shellcheck disable=SC1091
                source ${pkgs.stdenv}/setup
                export PATH="${lib.makeBinPath runtimeInputs}:$PATH"

                export BASHLOG_FILE=1
                export BASHLOG_FILE_PATH=debug.log
                # Use a build-specific directory for coordination
                BUILD_TMP=$(mktemp -d)
                PGDATA_DIR="$BUILD_TMP/pgdata"
                HTTP_MOCK_PID=""

                #shellcheck disable=SC2154
                mkdir -p "$out"

                # Function to log command execution with stdout and stderr
                function log_cmd {
                  local cmd_name="$1"
                  shift
                  log debug "Executing: $cmd_name $*"
                  local exit_code=0
                  echo "\$ $cmd_name $*" >> debug.log

                  "$cmd_name" "$@" >> debug.log 2>&1 || exit_code=$?
                  log debug "Exit code: $exit_code"
                  return $exit_code
                }

                function on_exit {
                  local exit_code=$?
                  if [ -n "$HTTP_MOCK_PID" ]; then
                    kill "$HTTP_MOCK_PID" 2>/dev/null || true
                  fi
                  if [ $exit_code -ne 0 ]; then
                    log error "An error occurred. Exit code: $exit_code"
                    log error "Debug logs:"
                    cat debug.log || log error "No debug.log file found"
                    log error "PostgreSQL log:"
                    cat "''${PGDATA_DIR}_logs/postgres.log" 2>/dev/null || log error "No PostgreSQL log found"
                  fi
                  if [ -f "$PGDATA_DIR/postmaster.pid" ]; then
                    pg_ctl -D "$PGDATA_DIR" stop -m fast >/dev/null 2>&1 || true
                  fi
                  # The server copies read-only files from the Nix store into its data directory.
                  chmod -R u+w "$BUILD_TMP" 2>/dev/null || true
                  rm -rf "$BUILD_TMP" || true
                }
                trap on_exit EXIT
                trap "" DEBUG

                # The macOS Nix sandbox does not isolate the network, so checks that run at the same time need different ports.
                # Ask the OS for a free one.
                PGPORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
                export PGPORT

                log info "Starting PostgreSQL ${pgpkg.version} on port $PGPORT"
                if ! log_cmd start-postgres-server ${pgpkg.version} "$PGPORT" --daemonize --datdir "$PGDATA_DIR"; then
                  log error "Failed to start PostgreSQL server"
                  exit 1
                fi

                for i in {1..60}; do
                  if log_cmd pg_isready -h localhost -p "$PGPORT" -U supabase_admin -q; then
                    log info "PostgreSQL is ready"
                    break
                  fi
                  sleep 1
                  if [ "$i" -eq 60 ]; then
                    log error "PostgreSQL failed to start"
                    exit 1
                  fi
                done

                ${suites.${suite}}
              '';
            };

          # One check per variant and suite, named like psql_17-regress.
          # Every supported major, named the way the psql_* packages are: 15, 17, orioledb-17.
          majors =
            builtins.attrNames self.supabase.supportedPostgresVersions.postgres
            ++ map (v: "orioledb-${v}") (builtins.attrNames self.supabase.supportedPostgresVersions.orioledb);
          variants = lib.concatMap (major: [
            "psql_${major}"
            "psql_${major}_slim"
          ]) majors;
          allSuites = [
            "isolation"
            "migrations"
            "prime"
            "regress"
            "smoke"
          ];
          # On OrioleDB, tables default to the orioledb access method, so the heap isolation specs don't apply.
          runs = { variant, suite }: !(lib.hasPrefix "psql_orioledb" variant && suite == "isolation");

          checkPairs = lib.filter runs (
            lib.cartesianProduct {
              variant = variants;
              suite = allSuites;
            }
          );

          postgresChecks = lib.listToAttrs (
            map (
              { variant, suite }:
              lib.nameValuePair "${variant}-${suite}" (
                pkgs.runCommand "check-${variant}-${suite}" { } (
                  lib.getExe (makeCheckHarness self'.packages."${variant}/bin" suite)
                )
              )
            ) checkPairs
          );
        in
        postgresChecks
        // {
          pg_upgrade_ship_logs =
            pkgs.runCommand "pg-upgrade-ship-logs"
              {
                nativeBuildInputs = [
                  pkgs.bash
                  pkgs.jq
                  pkgs.coreutils
                  pkgs.hostname
                ];
              }
              ''
                bash ${./tests/util/test-ship-logs.sh} ${../ansible/files/admin_api_scripts/pg_upgrade_scripts/common.sh}
                touch $out
              '';
          pg_upgrade_start_guard =
            let
              src = lib.fileset.toSource {
                root = ../.;
                fileset = lib.fileset.unions [
                  ../tests/pg_upgrade/test-start-guard.sh
                  ../ansible/files/admin_api_scripts/pg_upgrade_scripts/initiate.sh
                  ../ansible/files/admin_api_scripts/pg_upgrade_scripts/start_guard.sh
                ];
              };
            in
            pkgs.runCommand "pg-upgrade-start-guard-test" { } ''
              bash ${src}/tests/pg_upgrade/test-start-guard.sh
              touch $out
            '';
          inherit (self'.packages)
            cli-smoke-test
            docker-image-inputs
            docker-image-test
            goss
            image-size-analyzer
            pg_regress
            pg_isolation_regress
            pg-startup-profiler
            supabase-cli
            supascan
            wal-g-2
            wal-g-3
            ;
          devShell = self'.devShells.default;
        }
        // pkgs.lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
          schema-15 = self'.packages.schema-check-15;
          schema-17 = self'.packages.schema-check-17;
          schema-orioledb-17 = self'.packages.schema-check-orioledb-17;
        }
        // pkgs.lib.optionalAttrs pkgs.stdenv.isLinux (
          import ./ext/tests {
            inherit self;
            inherit pkgs;
          }
        )
        // pkgs.lib.optionalAttrs (pkgs.stdenv.isLinux) {
          site = import ./tests/site.nix { inherit self pkgs; };
          inherit (self'.packages)
            postgresql_15_debug
            postgresql_15_src
            postgresql_orioledb-17_debug
            postgresql_orioledb-17_src
            postgres-env-orioledb-17-debug
            postgresql_17_debug
            postgresql_17_src
            ;
          psql_orioledb-17_exts_orioledb_debug = self'.legacyPackages.psql_orioledb-17.exts.orioledb.debug;
          glibc-version-check =
            let
              checkScript = pkgs.writeNushellApplication {
                name = "check-glibc-version";
                runtimeInputs = [ pkgs.binutils ];
                text = builtins.readFile ./tools/check-glibc-version.nu;
              };
              # supautils is dlopened into already-running legacy pre-nix postgres, so it needs a lower floor than an AMI build.
              legacyPaths = [
                self'.legacyPackages.psql_15.exts.supautils
                self'.legacyPackages.psql_17.exts.supautils
                self'.legacyPackages."psql_orioledb-17".exts.supautils
              ];
              # gatekeeper is dlopened by the base os pam stack; pin it
              pamPaths = [ self'.packages.gatekeeper ];
            in
            pkgs.runCommand "glibc-version-check"
              {
                inherit legacyPaths pamPaths;
              }
              ''
                # 2.31: Ubuntu 20.04's glibc.
                ${lib.getExe checkScript} 2.31 $legacyPaths
                # 2.40: current core floor.
                ${lib.getExe checkScript} 2.40 $pamPaths
                touch $out
              '';
          collation-version-check =
            let
              baseline = "glibc-2.40-66";
              check =
                name: actual:
                lib.assertMsg (actual == baseline) ''
                  glibc version changed: baseline is ${baseline}, ${name} has ${actual}. Checked
                  glibc version, not actual collation data, as a proxy for collation drift.
                  This can change collation versions and require a reindex.
                  If this bump has been reviewed for collation safety, update the baseline in nix/checks.nix to match.
                '';
            in
            assert check "postgresql_15" self'.packages.postgresql_15.stdenv.cc.libc.name;
            assert check "postgresql_17" self'.packages.postgresql_17.stdenv.cc.libc.name;
            pkgs.runCommand "collation-version-check" { } "touch $out";
          glibc-collation = collation.compare reference pkgs;
          ubuntu-24-04-collation = collation.compareUbuntu "24.04" reference pkgs;
          ubuntu-20-04-collation = collation.compareUbuntu "20.04" reference pkgs;
          icu-pin = collation.icuPin {
            inherit reference;
            postgresqls = with self'.packages; [
              postgresql_15
              postgresql_17
              postgresql_orioledb-17
            ];
          };
        };
    };
}
