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
          # Create a testing harness for a PostgreSQL package. This is used for
          # 'nix flake check', and works with any PostgreSQL package you hand it.
          # deadnix: skip
          makeCheckHarness =
            pgpkg:
            {
              isSlim ? false,
            }:
            let
              isOrioleDB = lib.strings.hasPrefix "orioledb-" pgpkg.version;
              pg_prove = pkgs.perlPackages.TAPParserSourceHandlerpgTAP;
              inherit (self'.packages) pg_regress pg_isolation_regress;
              pgroonga = self'.legacyPackages."psql_${pgpkg.version}".exts.pgroonga;
              supautils = self'.legacyPackages."psql_${pgpkg.version}".exts.supautils;

              # Use different ports to allow parallel test runs
              # slim packages get their own ports to avoid conflicts
              pgPort =
                if (pgpkg.version == "17" && isSlim) then
                  "5538"
                else if (pgpkg.version == "15" && isSlim) then
                  "5539"
                else if (isOrioleDB && isSlim) then
                  "5540"
                else if (pgpkg.version == "17") then
                  "5535"
                else if (pgpkg.version == "15") then
                  "5536"
                else
                  "5537";

              # Script to generate shared_preload_libraries dynamically based on receipt.json
              generatePreloadLibs = pkgs.writeShellScript "generate-preload-libs" ''
                RECEIPT_FILE="$1"

                # Define which extensions should be preloaded (in order of priority)
                WANTED_EXTS=(
                  "pg_stat_statements"
                  "pgaudit"
                  "plpgsql"
                  "plpgsql_check"
                  "pg_cron"
                  "pg_net"
                  "pgsodium"
                  "timescaledb"
                  "auto_explain"
                  "pg_tle"
                  "plan_filter"
                  "supabase_vault"
                )

                # Extract available extensions from receipt
                AVAILABLE_EXTS=$(${pkgs.jq}/bin/jq -r '.extensions[].name' "$RECEIPT_FILE")

                # Build the preload list (comma-separated, no individual quotes)
                PRELOAD_LIST=""
                for ext in "''${WANTED_EXTS[@]}"; do
                  if echo "$AVAILABLE_EXTS" | grep -q "^$ext\$"; then
                    if [ -z "$PRELOAD_LIST" ]; then
                      PRELOAD_LIST="$ext"
                    else
                      PRELOAD_LIST="$PRELOAD_LIST, $ext"
                    fi
                  fi
                done

                echo "$PRELOAD_LIST"
              '';

              # Use the shared setup but with a test-specific name
              start-postgres-server-bin = pkgs-lib.makePostgresDevSetup {
                inherit pkgs pgroonga;
                name = "start-postgres-server-test";
                extraSubstitutions = {
                  PGSODIUM_GETKEY = "${getkey-script}/bin/pgsodium-getkey";
                  PGSQL_DEFAULT_PORT = pgPort;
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

              # Helper function to filter SQL files based on version
              filterTestFiles =
                version: dir:
                let
                  files = builtins.readDir dir;
                  # Get list of OrioleDB-specific test basenames, then strip the orioledb prefix from them
                  orioleDBVariants = pkgs.lib.pipe files [
                    builtins.attrNames
                    (builtins.filter (n: builtins.match "z_orioledb-17_.*\\.sql" n != null))
                    (map (n: builtins.substring 14 (pkgs.lib.stringLength n - 18) n)) # Remove "z_orioledb-17_" prefix (14 chars) and ".sql" suffix (4 chars)
                  ];
                  hasOrioleDBVariant = basename: builtins.elem basename orioleDBVariants;
                  isValidFile =
                    name:
                    let
                      isVersionSpecific = builtins.match "z_.*" name != null;
                      basename = builtins.substring 0 (pkgs.lib.stringLength name - 4) name; # Remove .sql
                      # Skip tests that don't work with OrioleDB
                      isSkippedForOrioleDB = isOrioleDB && builtins.elem basename orioleDBSkipTests;
                      matchesVersion =
                        if isSkippedForOrioleDB then
                          false
                        else if isVersionSpecific then
                          if isOrioleDB then
                            builtins.match "z_orioledb-17_.*" name != null
                          else if version == "17" then
                            builtins.match "z_17_.*" name != null
                          else
                            builtins.match "z_15_.*" name != null
                        else
                        # For common tests: exclude if OrioleDB variant exists and we're running OrioleDB
                        if isOrioleDB && hasOrioleDBVariant basename then
                          false
                        else
                          true;
                    in
                    pkgs.lib.hasSuffix ".sql" name && matchesVersion;
                in
                pkgs.lib.filterAttrs (name: _: isValidFile name) files;

              # Filter SQL test files
              filteredSqlTests = filterTestFiles pgpkg.version ./tests/sql;

              # Convert filtered tests to a sorted list of basenames (without extension)
              testList = pkgs.lib.mapAttrsToList (
                name: _: builtins.substring 0 (pkgs.lib.stringLength name - 4) name
              ) filteredSqlTests;

              sortedTestList = builtins.sort (a: b: a < b) testList;

              # Concurrency/isolation specs run via pg_isolation_regress (the stock
              # PostgreSQL isolation tester). Specs live in tests/isolation/specs/,
              # expected output in tests/isolation/expected/. Add new spec names here.
              isolationSpecList = [
                "merge_serialization"
              ];
            in
            pkgs.writeShellApplication rec {
              name = "postgres-${pgpkg.version}-check-harness";
              bashOptions = [
                "nounset"
                "pipefail"
              ];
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
                self'.packages.supabase-groonga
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
                  kill $HTTP_MOCK_PID 2>/dev/null || true
                  rm -rf "$BUILD_TMP"
                  if [ $exit_code -ne 0 ]; then
                    log error "An error occurred. Exit code: $exit_code"
                    log error "Debug logs:"
                    cat debug.log || log error "No debug.log file found"
                  fi
                }
                trap on_exit EXIT
                trap "" DEBUG

                function check_postgres_ready {
                  for i in {1..60}; do
                      if log_cmd pg_isready -h localhost -p ${pgPort} -U supabase_admin -q; then
                          log info "PostgreSQL is ready"
                          break
                      fi
                      sleep 1
                      if [ "$i" -eq 60 ]; then
                          log error "PostgreSQL failed to start"
                          exit 1
                      fi
                  done
                }

                # Start HTTP mock server for http extension tests
                export HTTP_MOCK_PORT_FILE="$BUILD_TMP/http-mock-port"

                log info "Starting HTTP mock server (will find free port)..."
                log_cmd ${pkgs.python3}/bin/python3 ${./tests/http-mock-server.py} &
                HTTP_MOCK_PID=$!

                # Clean up on exit

                # Wait for server to start and write port file
                for i in {1..10}; do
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

                # Export the port for use in SQL tests
                export HTTP_MOCK_PORT

                # The continuity suite's ext_pg_net case uses the same mock as its echo server
                export CONTINUITY_ECHO_URL="http://localhost:$HTTP_MOCK_PORT"

                #First we need to create a generic pg cluster for pgtap tests and run those
                export GRN_PLUGINS_DIR=${self'.packages.supabase-groonga}/lib/groonga/plugins
                PGTAP_CLUSTER=$(mktemp -d)
                log info "Creating temporary PostgreSQL cluster at $PGTAP_CLUSTER"
                log_cmd initdb --locale=C --username=supabase_admin -D "$PGTAP_CLUSTER"

                # Generate preload libraries list dynamically from receipt.json
                PRELOAD_LIBRARIES=$(${generatePreloadLibs} ${pgpkg}/receipt.json)
                log info "Generated preload libraries: $PRELOAD_LIBRARIES"

                substitute ${./tests/postgresql.conf.in} "$PGTAP_CLUSTER"/postgresql.conf \
                  --subst-var-by PGSODIUM_GETKEY_SCRIPT "${getkey-script}/bin/pgsodium-getkey" \
                  --subst-var-by PRELOAD_LIBRARIES "$PRELOAD_LIBRARIES"

                # Check if postgresql.conf exists
                if [ ! -f "$PGTAP_CLUSTER/postgresql.conf" ]; then
                  log error "postgresql.conf is missing!"
                  exit 1
                fi

                {
                  echo "listen_addresses = '127.0.0.1'"
                  echo "port = ${pgPort}"

                  echo "dynamic_library_path = '${supautils}/lib:\$libdir'"
                  echo "output_plugin_libraries = 'pgoutput, test_decoding, wal2json'"
                  echo "session_preload_libraries = 'supautils'"
                } >> "$PGTAP_CLUSTER"/postgresql.conf

                # Configure OrioleDB if running orioledb-17 check
                if ${lib.boolToString isOrioleDB}; then
                  log info "Configuring OrioleDB..."

                  # Add orioledb to shared_preload_libraries
                  perl -pi -e "s/(shared_preload_libraries = ')/\$1orioledb, /" "$PGTAP_CLUSTER/postgresql.conf"
                  log info "OrioleDB added to shared_preload_libraries"
                fi

                log info "Checking shared_preload_libraries setting:"
                log info "$(grep -rn "shared_preload_libraries" "$PGTAP_CLUSTER"/postgresql.conf)"

                log info "Configuring local auth"
                echo "host all all 127.0.0.1/32 trust" >> "$PGTAP_CLUSTER/pg_hba.conf"

                # PostgreSQL startup
                if [[ "$(uname)" == "Darwin" ]]; then
                  log_cmd pg_ctl -D "$PGTAP_CLUSTER" -l "$PGTAP_CLUSTER/postgresql.log" -o "-k $PGTAP_CLUSTER -p ${pgPort} -d 5" start
                else
                  mkdir -p "$PGTAP_CLUSTER/sockets"
                  log_cmd pg_ctl -D "$PGTAP_CLUSTER" -l "$PGTAP_CLUSTER/postgresql.log" -o "-k $PGTAP_CLUSTER/sockets -p ${pgPort} -d 5" start
                fi || {
                  log error "pg_ctl failed to start PostgreSQL"
                  log error "Contents of postgresql.log:"
                  cat "$PGTAP_CLUSTER"/postgresql.log
                  exit 1
                }

                log info "Waiting for PostgreSQL to be ready..."
                check_postgres_ready

                log info "Creating test database"
                log_cmd createdb -p ${pgPort} -h localhost --username=supabase_admin testing

                # Create orioledb extension if running orioledb-17 check (before prime.sql)
                if ${lib.boolToString isOrioleDB}; then
                  log info "Creating orioledb extension..."
                  log_cmd psql -p ${pgPort} -h localhost --username=supabase_admin -d testing -c "CREATE EXTENSION IF NOT EXISTS orioledb;"
                fi

                log info "Loading prime SQL file (full extension set)"
                if ! log_cmd psql -p ${pgPort} -h localhost --username=supabase_admin -d testing -v ON_ERROR_STOP=1 -Xf ${./tests/prime.sql}; then
                  log error "Error executing SQL file. PostgreSQL log content:"
                  cat "$PGTAP_CLUSTER"/postgresql.log
                  pg_ctl -D "$PGTAP_CLUSTER" stop
                  exit 1
                fi
                log info "Loading prime-superuser SQL file (extensions excluded from supautils privileged list)"
                if ! log_cmd psql -p ${pgPort} -h localhost --username=supabase_admin -d testing -v ON_ERROR_STOP=1 -Xf ${./tests/prime-superuser.sql}; then
                  log error "Error executing prime-superuser SQL file. PostgreSQL log content:"
                  cat "$PGTAP_CLUSTER"/postgresql.log
                  pg_ctl -D "$PGTAP_CLUSTER" stop
                  exit 1
                fi

                # Create a table to store test configuration
                log info "Creating test_config table"
                log_cmd psql -p ${pgPort} -h localhost --username=supabase_admin -d testing -c "
                  CREATE TABLE IF NOT EXISTS test_config (key TEXT PRIMARY KEY, value TEXT);
                  INSERT INTO test_config (key, value) VALUES ('http_mock_port', '$HTTP_MOCK_PORT')
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                  INSERT INTO test_config (key, value) VALUES ('http_mock_host', 'localhost')
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                "
                SORTED_DIR=$(mktemp -d)
                for t in $(printf "%s\n" ${builtins.concatStringsSep " " sortedTestList}); do
                  log info "Running pgtap test: $t.sql"
                  #XXX enable ON_ERROR_STOP ?
                  log_cmd psql -p ${pgPort} -h localhost --username=supabase_admin -d testing -f "${./tests/sql}/$t.sql"
                done
                rm -rf "$SORTED_DIR"
                log_cmd pg_ctl -D "$PGTAP_CLUSTER" stop
                rm -rf "$PGTAP_CLUSTER"

                # End of pgtap tests
                # from here on out we are running pg_regress tests, we use a different cluster for this
                # which is start by the start-postgres-server-bin script
                # start-postgres-server-bin script closely matches our AMI setup, configurations and migrations

                log info "Starting PostgreSQL server for pg_regress tests"
                unset GRN_PLUGINS_DIR
                REGRESS_DATDIR=$(mktemp -d)
                if ! log_cmd ${start-postgres-server-bin}/bin/start-postgres-server ${pgpkg.version} --daemonize --datdir "$REGRESS_DATDIR"; then
                  log error "Failed to start PostgreSQL server for pg_regress tests"
                  exit 1
                fi

                check_postgres_ready

                # Create orioledb extension if running orioledb-17 check (before prime.sql)
                if ${lib.boolToString isOrioleDB}; then
                  log info "Creating orioledb extension for pg_regress tests..."
                  log_cmd psql -p ${pgPort} -h localhost --no-password --username=supabase_admin -d postgres -c "CREATE EXTENSION IF NOT EXISTS orioledb;"
                fi

                log info "Loading prime SQL file (full extension set)"
                if ! log_cmd psql -p ${pgPort} -h localhost --no-password --username=supabase_admin -d postgres -v ON_ERROR_STOP=1 -Xf ${./tests/prime.sql} 2>&1; then
                  log error "Error executing SQL file"
                  exit 1
                fi
                log info "Loading prime-superuser SQL file (extensions excluded from supautils privileged list)"
                if ! log_cmd psql -p ${pgPort} -h localhost --no-password --username=supabase_admin -d postgres -v ON_ERROR_STOP=1 -Xf ${./tests/prime-superuser.sql} 2>&1; then
                  log error "Error executing prime-superuser SQL file"
                  exit 1
                fi

                # Create a table to store test configuration for pg_regress tests
                log info "Creating test_config table for pg_regress tests"
                log_cmd psql -p ${pgPort} -h localhost --no-password --username=supabase_admin -d postgres -c "
                  CREATE TABLE IF NOT EXISTS test_config (key TEXT PRIMARY KEY, value TEXT);
                  INSERT INTO test_config (key, value) VALUES ('http_mock_port', '$HTTP_MOCK_PORT')
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                  INSERT INTO test_config (key, value) VALUES ('http_mock_host', 'localhost')
                  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                "

                #shellcheck disable=SC2154
                mkdir -p "$out/regression_output"

                log info "Running pg_regress tests (${builtins.toString (builtins.length sortedTestList)} tests)"

                if ! log_cmd pg_regress \
                  --use-existing \
                  --dbname=postgres \
                  --inputdir=${./tests} \
                  --outputdir="$out/regression_output" \
                  --host=localhost \
                  --port=${pgPort} \
                  --user=supabase_admin \
                  ${builtins.concatStringsSep " " sortedTestList} 2>&1; then
                  log error "pg_regress tests failed"
                  cat "$out/regression_output/regression.diffs"
                  exit 1
                fi
                log info "pg_regress tests completed successfully"

                # Isolation (concurrency) tests via pg_isolation_regress -- the stock
                # PostgreSQL isolation tester shipped in the build. Reuses the same
                # running server as pg_regress (--use-existing). These specs target
                # core/heap + contrib concurrency behaviour. Skipped on:
                #   - orioledb ships its own isolation suite for its storage-engine concurrency semantics.
                if ${lib.boolToString isOrioleDB}; then
                  log info "orioledb variant detected - skipping isolation tests (orioledb has its own isolation suite)"
                else
                  log info "Running pg_isolation_regress tests (${builtins.toString (builtins.length isolationSpecList)} specs)"
                  mkdir -p "$out/isolation_output"
                  if ! log_cmd pg_isolation_regress \
                    --use-existing \
                    --dbname=postgres \
                    --inputdir=${./tests/isolation} \
                    --outputdir="$out/isolation_output" \
                    --host=localhost \
                    --port=${pgPort} \
                    --user=supabase_admin \
                    ${builtins.concatStringsSep " " isolationSpecList} 2>&1; then
                    log error "pg_isolation_regress tests failed"
                    cat "$out/isolation_output/output_iso/regression.diffs" 2>/dev/null || cat "$out/isolation_output/regression.diffs" 2>/dev/null || true
                    exit 1
                  fi
                  log info "pg_isolation_regress tests completed successfully"
                fi

                log info "Running migrations tests"
                if ! log_cmd pg_prove -p ${pgPort} -U supabase_admin -h localhost -d postgres -v ${../migrations/tests}/test.sql; then
                  log error "Migrations tests failed"
                  exit 1
                fi
                log info "Migrations tests completed successfully"

                log info "Running smoke tests"
                if ! log_cmd pg_prove -p ${pgPort} -U supabase_admin -h localhost -d postgres -v ${./tests/smoke}/*.sql; then
                  log error "Smoke tests failed"
                  exit 1
                fi
                log info "Smoke tests completed successfully"

                # Done with this cluster: stop it so a later suite can start a fresh one on the same port
                log_cmd pg_ctl -D "$REGRESS_DATDIR" stop -m fast

                # The continuity suite assumes heap tables; the orioledb cluster
                # creates orioledb-AM tables by default, so skip it there for now.
                if ${lib.boolToString isOrioleDB}; then
                  log info "Skipping continuity suite conformance on orioledb"
                else
                  # The suite checks what a fresh project sees, so it gets its own cluster:
                  # the one above has prime.sql's extensions (created as supabase_admin) and
                  # whatever the regress, migrations and smoke tests left behind.
                  log info "Starting a fresh PostgreSQL server for continuity conformance"
                  if ! log_cmd ${start-postgres-server-bin}/bin/start-postgres-server ${pgpkg.version} --daemonize --datdir "$(mktemp -d)"; then
                    log error "Failed to start PostgreSQL server for continuity conformance"
                    exit 1
                  fi
                  check_postgres_ready

                  log info "Running continuity suite conformance"
                  if ! PGHOST=localhost PGPORT=${pgPort} PGUSER=postgres PGDATABASE=postgres \
                    log_cmd bash ${../tests/continuity}/conform.sh; then
                    log error "Continuity conformance failed"
                    exit 1
                  fi
                  log info "Continuity conformance completed successfully"
                  # log_cmd keeps output in debug.log, so surface the summary and n/a cases
                  grep -E "^conform(:| .*: n/a)" debug.log | while read -r line; do log info "$line"; done
                fi
              '';
            };
        in
        {
          psql_15 = pkgs.runCommand "run-check-harness-psql-15" { } (
            lib.getExe (makeCheckHarness self'.packages."psql_15/bin" { })
          );
          psql_17 = pkgs.runCommand "run-check-harness-psql-17" { } (
            lib.getExe (makeCheckHarness self'.packages."psql_17/bin" { })
          );
          psql_orioledb-17 = pkgs.runCommand "run-check-harness-psql-orioledb-17" { } (
            lib.getExe (makeCheckHarness self'.packages."psql_orioledb-17/bin" { })
          );
          psql_15_slim = pkgs.runCommand "run-check-harness-psql-15-slim" { } (
            lib.getExe (makeCheckHarness self'.packages."psql_15_slim/bin" { isSlim = true; })
          );
          psql_17_slim = pkgs.runCommand "run-check-harness-psql-17-slim" { } (
            lib.getExe (makeCheckHarness self'.packages."psql_17_slim/bin" { isSlim = true; })
          );
          psql_orioledb-17_slim = pkgs.runCommand "run-check-harness-psql-orioledb-17-slim" { } (
            lib.getExe (makeCheckHarness self'.packages."psql_orioledb-17_slim/bin" { isSlim = true; })
          );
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
