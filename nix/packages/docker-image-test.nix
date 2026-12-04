{
  writeShellApplication,
  coreutils,
  gnused,
  gnutar,
  python3,
  psql_15,
  psql_17,
  psql_orioledb-17,
  pg_regress,
  supascan,
  closureInfo,
}:
writeShellApplication {
  name = "docker-image-test";
  runtimeInputs = [
    coreutils
    gnused
    gnutar
    python3
  ];
  text = ''
    # Test a PostgreSQL Docker image against the pg_regress test suite
    #
    # Usage:
    #   nix run .#docker-image-test -- Dockerfile-17
    #   nix run .#docker-image-test -- --no-build Dockerfile-15
    #   nix run .#docker-image-test -- --target variant-17 Dockerfile-multigres
    #   nix run .#docker-image-test -- --no-build --target variant-orioledb-17 Dockerfile-multigres

    set -euo pipefail

    # Find repo root (where Dockerfiles live)
    REPO_ROOT="$(pwd)"
    TESTS_DIR="$REPO_ROOT/nix/tests"
    TESTS_SQL_DIR="$TESTS_DIR/sql"
    HTTP_MOCK_SERVER="$TESTS_DIR/http-mock-server.py"
    CONTAINER_NAME=""
    IMAGE_TAG=""
    POSTGRES_USER="supabase_admin"
    POSTGRES_DB="postgres"
    POSTGRES_PASSWORD="postgres"
    OUTPUT_DIR=""
    HTTP_MOCK_PORT=""
    HTTP_MOCK_PID=""
    KEEP_CONTAINER=false
    TARGET=""

    # Colors for output
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    NC='\033[0m'

    log_info() { echo -e "''${GREEN}[INFO]''${NC} $1"; }
    log_warn() { echo -e "''${YELLOW}[WARN]''${NC} $1"; }
    log_error() { echo -e "''${RED}[ERROR]''${NC} $1"; }

    print_help() {
        cat << 'EOF'
    Usage: nix run .#docker-image-test -- [OPTIONS] DOCKERFILE

    Test a PostgreSQL Docker image against the pg_regress test suite.

    Arguments:
      DOCKERFILE    The Dockerfile to build and test (e.g., Dockerfile-17)

    Options:
      -h, --help         Show this help message
      --no-build         Skip building the image (use existing)
      --keep             Keep the container running after tests (for debugging)
      --target TARGET    Build target (required for Dockerfile-multigres)
                         Values: variant-17, variant-orioledb-17

    Examples:
      nix run .#docker-image-test -- Dockerfile-17
      nix run .#docker-image-test -- Dockerfile-15
      nix run .#docker-image-test -- Dockerfile-orioledb-17
      nix run .#docker-image-test -- --no-build Dockerfile-17
      nix run .#docker-image-test -- --target variant-17 Dockerfile-multigres
      nix run .#docker-image-test -- --target variant-orioledb-17 Dockerfile-multigres
      nix run .#docker-image-test -- --no-build --target variant-17 Dockerfile-multigres
    EOF
    }

    get_version_info() {
        local dockerfile="$1"
        case "$dockerfile" in
            Dockerfile-15) echo "15 5436" ;;
            Dockerfile-17) echo "17 5435" ;;
            Dockerfile-orioledb-17) echo "orioledb-17 5437" ;;
            Dockerfile-multigres)
                case "''${TARGET}" in
                    variant-17)          echo "multigres-17 5438" ;;
                    variant-orioledb-17) echo "multigres-orioledb-17 5439" ;;
                    *)
                        log_error "Dockerfile-multigres requires --target (variant-17 or variant-orioledb-17)"
                        exit 1
                        ;;
                esac
                ;;
            *)
                log_error "Unknown Dockerfile: $dockerfile"
                log_error "Supported: Dockerfile-15, Dockerfile-17, Dockerfile-orioledb-17, Dockerfile-multigres"
                exit 1
                ;;
        esac
    }

    # Tests to skip for OrioleDB
    ORIOLEDB_SKIP_TESTS=(
        "index_advisor"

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
    )

    # Tests to skip for multigres images (pgsodium not installed; vault has z_multigres-17_ variant)
    MULTIGRES_SKIP_TESTS=(
        "pgsodium"
        "vault"
    )

    MULTIGRES_ORIOLEDB_SKIP_TESTS=("''${ORIOLEDB_SKIP_TESTS[@]}" "''${MULTIGRES_SKIP_TESTS[@]}")

    get_test_list() {
        local version="$1"
        local tests=()

        # Build list of OrioleDB-specific test basenames (these override non-z_ tests)
        local orioledb_variants=()
        for f in "$TESTS_SQL_DIR"/z_orioledb-17_*.sql; do
            if [[ -f "$f" ]]; then
                local variant_name
                variant_name=$(basename "$f" .sql)
                local base_name="''${variant_name#z_orioledb-17_}"
                orioledb_variants+=("$base_name")
            fi
        done

        # Build list of multigres-17-specific test basenames
        local multigres_17_variants=()
        for f in "$TESTS_SQL_DIR"/z_multigres-17_*.sql; do
            if [[ -f "$f" ]]; then
                local variant_name
                variant_name=$(basename "$f" .sql)
                local base_name="''${variant_name#z_multigres-17_}"
                multigres_17_variants+=("$base_name")
            fi
        done

        # Build list of multigres-orioledb-17-specific test basenames
        local multigres_orioledb_variants=()
        for f in "$TESTS_SQL_DIR"/z_multigres-orioledb-17_*.sql; do
            if [[ -f "$f" ]]; then
                local variant_name
                variant_name=$(basename "$f" .sql)
                local base_name="''${variant_name#z_multigres-orioledb-17_}"
                multigres_orioledb_variants+=("$base_name")
            fi
        done

        for f in "$TESTS_SQL_DIR"/*.sql; do
            local _basename
            _basename=$(basename "$f" .sql)

            # Apply skip list for the current version
            local should_skip=false
            case "$version" in
                orioledb-17)
                    for skip_test in "''${ORIOLEDB_SKIP_TESTS[@]}"; do
                        if [[ "$_basename" == "$skip_test" ]]; then
                            should_skip=true
                            break
                        fi
                    done
                    ;;
                multigres-17)
                    for skip_test in "''${MULTIGRES_SKIP_TESTS[@]}"; do
                        if [[ "$_basename" == "$skip_test" ]]; then
                            should_skip=true
                            break
                        fi
                    done
                    ;;
                multigres-orioledb-17)
                    for skip_test in "''${MULTIGRES_ORIOLEDB_SKIP_TESTS[@]}"; do
                        if [[ "$_basename" == "$skip_test" ]]; then
                            should_skip=true
                            break
                        fi
                    done
                    ;;
            esac
            if [[ "$should_skip" == "true" ]]; then
                continue
            fi

            if [[ "$_basename" == z_* ]]; then
                case "$version" in
                    15)                    [[ "$_basename" == z_15_* ]]                    && tests+=("$_basename") ;;
                    17)                    [[ "$_basename" == z_17_* ]]                    && tests+=("$_basename") ;;
                    orioledb-17)           [[ "$_basename" == z_orioledb-17_* ]]           && tests+=("$_basename") ;;
                    multigres-17)          [[ "$_basename" == z_multigres-17_* ]]          && tests+=("$_basename") ;;
                    multigres-orioledb-17) [[ "$_basename" == z_multigres-orioledb-17_* ]] && tests+=("$_basename") ;;
                esac
            else
                # For variant versions, use z_ overrides where they exist instead of the base test
                if [[ "$version" == "orioledb-17" ]]; then
                    local has_variant=false
                    for variant in "''${orioledb_variants[@]}"; do
                        if [[ "$_basename" == "$variant" ]]; then
                            has_variant=true
                            break
                        fi
                    done
                    if [[ "$has_variant" == "false" ]]; then
                        tests+=("$_basename")
                    fi
                elif [[ "$version" == "multigres-17" ]]; then
                    local has_variant=false
                    for variant in "''${multigres_17_variants[@]}"; do
                        if [[ "$_basename" == "$variant" ]]; then
                            has_variant=true
                            break
                        fi
                    done
                    if [[ "$has_variant" == "false" ]]; then
                        tests+=("$_basename")
                    fi
                elif [[ "$version" == "multigres-orioledb-17" ]]; then
                    local has_variant=false
                    for variant in "''${multigres_orioledb_variants[@]}"; do
                        if [[ "$_basename" == "$variant" ]]; then
                            has_variant=true
                            break
                        fi
                    done
                    if [[ "$has_variant" == "false" ]]; then
                        tests+=("$_basename")
                    fi
                else
                    tests+=("$_basename")
                fi
            fi
        done

        printf '%s\n' "''${tests[@]}" | sort
    }

    cleanup() {
        local exit_code=$?

        if [[ -n "$HTTP_MOCK_PID" ]]; then
            kill "$HTTP_MOCK_PID" 2>/dev/null || true
        fi

        if [[ -n "$CONTAINER_NAME" ]] && [[ "$KEEP_CONTAINER" != "true" ]]; then
            log_info "Cleaning up container $CONTAINER_NAME..."
            docker rm -f "$CONTAINER_NAME" 2>/dev/null || true
        fi

        if [[ -n "$OUTPUT_DIR" ]] && [[ -d "$OUTPUT_DIR" ]]; then
            if [[ $exit_code -ne 0 ]]; then
                log_info "Test output preserved at: $OUTPUT_DIR"
            else
                rm -rf "$OUTPUT_DIR"
            fi
        fi

        exit $exit_code
    }

    trap cleanup EXIT

    wait_for_postgres() {
        local host="$1"
        local port="$2"
        local max_attempts=60
        local attempt=1

        log_info "Waiting for PostgreSQL to be ready..."

        while [[ $attempt -le $max_attempts ]]; do
            if "$PG_ISREADY_PATH" -h "$host" -p "$port" -U "$POSTGRES_USER" -q 2>/dev/null; then
                log_info "PostgreSQL is ready"
                return 0
            fi
            sleep 1
            ((attempt++))
        done

        log_error "PostgreSQL failed to start after ''${max_attempts}s"
        return 1
    }

    # Verify the pinned uid/gid of the postgres and wal-g users with supascan.
    # The baseline lives in audit-specs/baselines/docker.
    # supascan is the normal Nix build, so it needs its Nix closure (glibc, goss, ...).
    # Copy the store paths the image does not already have, in one tar stream.
    # Run the baseline as root in the container.
    # Remove what was copied only if the check passed, so a failure can be inspected.
    verify_user_ids() {
        local container="$1"
        local missing=()
        local dir=/tmp/supascan-baseline

        docker exec -u root "$container" mkdir -p /nix/store "$dir"
        readarray -t missing < <(comm -23 \
            <(sort "${closureInfo { rootPaths = [ supascan ]; }}/store-paths") \
            <(docker exec "$container" find /nix/store -mindepth 1 -maxdepth 1 | sort))
        if (( ''${#missing[@]} > 0 )); then
            printf '%s\n' "''${missing[@]#/}" | tar -C / -cf - -T - | docker cp - "$container:/"
        fi
        docker cp "$REPO_ROOT/audit-specs/baselines/docker/." "$container:$dir/"

        if ! docker exec -u root "$container" "${supascan}/bin/supascan" validate --verbose "$dir"; then
            log_error "postgres or wal-g uid/gid does not match the docker baseline"
            exit 1
        fi

        docker exec -u root "$container" rm -rf "$dir" "''${missing[@]}"
        log_info "  ✓ docker baseline passed"
    }

    # Verify pgctld integration for multigres images.
    # Runs a short-lived pgctld cluster in /tmp (separate from the SQL-test postgres).
    # Tests: container user is postgres, /usr/local/bin/pgctld works, pgctld init+start
    # succeeds with NO extra flags, and (orioledb variant) orioledb loads automatically.
    verify_pgctld_integration() {
        local container="$1"
        local version="$2"
        local pooler_dir="/tmp/pgctld-verify"

        log_info "=== pgctld integration checks ==="

        # 1. Container must run as postgres (not root) — initdb refuses root
        local container_user
        container_user=$(docker exec "$container" id -u -n)
        if [[ "$container_user" != "postgres" ]]; then
            log_error "Container user is '$container_user', expected 'postgres' — USER directive missing"
            exit 1
        fi
        log_info "  ✓ container user: $container_user"

        # 2. /usr/local/bin/pgctld must exist (k8s manifest hardcodes this path)
        if ! docker exec "$container" test -e /usr/local/bin/pgctld; then
            log_error "  /usr/local/bin/pgctld not found"
            exit 1
        fi
        log_info "  ✓ /usr/local/bin/pgctld exists"

        docker exec "$container" sh -c '
            cd "$(dirname "$(readlink -f /nix/var/nix/profiles/default/bin/pgctld)")"
            for f in pgbackrest-archive-wal pgbackrest-restore-wal; do
                [ -x "$f" ] || exit 1
            done
        ' || {
            log_error "  pgbackrest WAL executables missing beside pgctld"
            exit 1
        }
        log_info "  ✓ pgbackrest WAL executables exist"

        # 3. pgctld init must succeed with no extra flags (tests USER postgres fix)
        local init_out
        init_out=$(docker exec -e PGDATA="$pooler_dir/pg_data" "$container" sh -c "/usr/local/bin/pgctld init --pooler-dir $pooler_dir 2>&1")
        if ! echo "$init_out" | grep -q "initialized successfully"; then
            log_error "  pgctld init failed: $init_out"
            exit 1
        fi
        log_info "  ✓ pgctld init --pooler-dir $pooler_dir"

        # 4. pgctld start must succeed
        local start_out
        start_out=$(docker exec -e PGDATA="$pooler_dir/pg_data" "$container" sh -c "/usr/local/bin/pgctld start --pooler-dir $pooler_dir 2>&1")
        if ! echo "$start_out" | grep -q "started successfully"; then
            log_error "  pgctld start failed: $start_out"
            exit 1
        fi
        log_info "  ✓ pgctld start --pooler-dir $pooler_dir"

        # 5. session_preload_libraries must include supautils — pgctld renders
        # postgresql.conf from a separate template
        # (/etc/pgctld-custom/*.conf.tmpl) than the static
        # /etc/postgresql/postgresql.conf the SQL regression suite uses, so
        # that suite alone can't catch supautils being missing from the
        # template.
        local session_pl
        session_pl=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SHOW session_preload_libraries;\" 2>&1") || true
        if ! echo "$session_pl" | grep -q "supautils"; then
            log_error "  supautils not in session_preload_libraries (got: $session_pl)"
            log_error "  Check that the pgctld config template sets session_preload_libraries = 'supautils'"
            exit 1
        fi
        log_info "  ✓ session_preload_libraries contains supautils"

        # 6. supautils.conf's actual policy must be loaded (not just the
        # library) — supautils.policy_grants should contain the
        # realtime.messages grant real supautils.conf.j2 defines.
        local policy_grants
        policy_grants=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SHOW supautils.policy_grants;\" 2>&1") || true
        if ! echo "$policy_grants" | grep -q "realtime.messages"; then
            log_error "  supautils.policy_grants missing expected policy (got: $policy_grants)"
            log_error "  Check that the pgctld config template includes /etc/postgresql-custom/supautils.conf"
            exit 1
        fi
        log_info "  ✓ supautils.conf policy loaded (policy_grants set)"

        # 7. multigres_probe must come out of the init manifest closed:
        # NOLOGIN and no password, so nothing can log in as it until the
        # deployment enables it. It must also have no BYPASSRLS, connection
        # limit 2, statement_timeout 2s, a search_path without public, and
        # its queries kept out of pg_stat_statements and the Postgres logs
        # (errors are still logged, without the query text), and its role
        # pinned to itself so a database-wide default role cannot switch it.
        # The name must be reserved so non-superusers cannot alter or drop it.
        local probe_role
        probe_role=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SELECT rolcanlogin, rolsuper, rolbypassrls, rolconnlimit FROM pg_roles WHERE rolname = 'multigres_probe';\" 2>&1") || true
        if [[ "$probe_role" != "f|f|f|2" ]]; then
            log_error "  multigres_probe attributes wrong (got: '$probe_role', want: 'f|f|f|2')"
            exit 1
        fi
        log_info "  ✓ multigres_probe is NOLOGIN NOSUPERUSER NOBYPASSRLS CONNECTION LIMIT 2"

        local probe_no_password
        probe_no_password=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SELECT rolpassword IS NULL FROM pg_authid WHERE rolname = 'multigres_probe';\" 2>&1") || true
        if [[ "$probe_no_password" != "t" ]]; then
            log_error "  multigres_probe must have no password after init (got: '$probe_no_password', want: 't')"
            exit 1
        fi
        log_info "  ✓ multigres_probe has no password"

        local probe_settings
        local want_settings="auto_explain.log_min_duration=-1"
        want_settings+="|log_duration=off"
        want_settings+="|log_min_duration_statement=-1"
        want_settings+="|log_min_error_statement=panic"
        want_settings+="|log_min_messages=error"
        want_settings+="|log_statement=none"
        want_settings+="|pg_stat_statements.track=none"
        want_settings+="|pgaudit.log=none"
        want_settings+="|role=multigres_probe"
        want_settings+="|search_path=pg_catalog, pg_temp, multigres"
        want_settings+="|statement_timeout=2s"
        probe_settings=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SELECT string_agg(c, '|' ORDER BY convert_to(c, 'UTF8')) FROM pg_db_role_setting, unnest(setconfig) AS c WHERE setrole = 'multigres_probe'::regrole AND setdatabase = 0;\" 2>&1") || true
        if [[ "$probe_settings" != "$want_settings" ]]; then
            log_error "  multigres_probe settings wrong (got: '$probe_settings', want: '$want_settings')"
            exit 1
        fi
        log_info "  ✓ multigres_probe settings: $want_settings"

        local reserved_roles
        reserved_roles=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SHOW supautils.reserved_roles;\" 2>&1") || true
        if ! echo "$reserved_roles" | grep -qw "multigres_probe"; then
            log_error "  multigres_probe not in supautils.reserved_roles (got: $reserved_roles)"
            exit 1
        fi
        log_info "  ✓ multigres_probe is in supautils.reserved_roles"

        if [[ "$version" == "multigres-orioledb-17" ]]; then
            # 8. /usr/local/bin/pgctld must be a wrapper script (not a plain symlink)
            local first_line
            first_line=$(docker exec "$container" sh -c "head -1 /usr/local/bin/pgctld")
            if [[ "$first_line" != "#!/bin/sh" ]]; then
                log_error "  /usr/local/bin/pgctld is not a wrapper script (first line: $first_line)"
                exit 1
            fi
            log_info "  ✓ /usr/local/bin/pgctld is a wrapper script"

            # 9. shared_preload_libraries must include orioledb — injected by wrapper, no flags needed
            local spl
            spl=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
                psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                    -tAc \"SHOW shared_preload_libraries;\" 2>&1") || true
            if ! echo "$spl" | grep -q "orioledb"; then
                log_error "  orioledb not in shared_preload_libraries (got: $spl)"
                log_error "  Check that wrapper script injects --postgres-config-template"
                exit 1
            fi
            log_info "  ✓ shared_preload_libraries contains orioledb"

            # 10. default_table_access_method must be orioledb
            local tam
            tam=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
                psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                    -tAc \"SHOW default_table_access_method;\" 2>&1") || true
            if ! echo "$tam" | grep -q "orioledb"; then
                log_error "  default_table_access_method is not orioledb (got: $tam)"
                exit 1
            fi
            log_info "  ✓ default_table_access_method = orioledb"
        fi

        # Shut down the pgctld test cluster so it doesn't hold the unix socket
        docker exec "$container" sh -c "
            pg_ctl stop -D $pooler_dir/pg_data -m immediate 2>/dev/null || true
        "
        log_info "=== pgctld integration checks passed ==="
    }

    # Derived images extend day-0 init by appending a role:path entry to the
    # inherited POSTGRES_INITDB_SQL_DIRS. pgctld reads list env vars through
    # viper, which splits on whitespace, not commas. Verify such a dir runs after the base
    # manifest (the postgres role and base schema already exist) and as the
    # role named in its entry.
    verify_init_sql_extension_point() {
        local container="$1"
        local pooler_dir="/tmp/pgctld-extension"
        local extension_dir="/tmp/pgctld-extension-init"
        local extension_sql="DO \$\$ BEGIN IF to_regrole('authenticator') IS NULL THEN RAISE EXCEPTION 'base init has not run'; END IF; END \$\$; CREATE TABLE public.extension_init_marker (id int);"

        log_info "=== init SQL extension point checks ==="

        printf '%s\n' "$extension_sql" | docker exec -i "$container" \
            sh -c "mkdir -p $extension_dir && cat > $extension_dir/10-extension.sql"

        local init_out
        init_out=$(docker exec -e PGDATA="$pooler_dir/pg_data" "$container" sh -c "
            POSTGRES_INITDB_SQL_DIRS=\"\$POSTGRES_INITDB_SQL_DIRS postgres:$extension_dir\" \
                /usr/local/bin/pgctld init --pooler-dir $pooler_dir 2>&1") || true
        if ! echo "$init_out" | grep -q "initialized successfully"; then
            log_error "  pgctld init with appended init SQL dir failed: $init_out"
            exit 1
        fi
        log_info "  ✓ pgctld init ran base + appended init SQL dirs"

        local start_out
        start_out=$(docker exec -e PGDATA="$pooler_dir/pg_data" "$container" sh -c "/usr/local/bin/pgctld start --pooler-dir $pooler_dir 2>&1") || true
        if ! echo "$start_out" | grep -q "started successfully"; then
            log_error "  pgctld start failed: $start_out"
            exit 1
        fi

        local marker_owner
        marker_owner=$(docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$container" sh -c "
            psql -U $POSTGRES_USER -d postgres -h $pooler_dir/pg_sockets \
                -tAc \"SELECT tableowner FROM pg_tables WHERE schemaname = 'public' AND tablename = 'extension_init_marker';\" 2>&1") || true
        if [[ "$marker_owner" != "postgres" ]]; then
            log_error "  extension_init_marker owner wrong (got: '$marker_owner', want: 'postgres')"
            exit 1
        fi
        log_info "  ✓ appended init SQL dir ran after base init, as postgres"

        docker exec "$container" sh -c "
            pg_ctl stop -D $pooler_dir/pg_data -m immediate 2>/dev/null || true
        "
        log_info "=== init SQL extension point checks passed ==="
    }

    # Bootstrap a multigres container: initdb + pg_ctl start + create supabase_admin + run migrations
    # Multigres images use "tail -f /dev/null" as entrypoint so postgres must be started manually.
    start_multigres_postgres() {
        local container="$1"

        log_info "Multigres: initializing PostgreSQL cluster..."
        docker exec -u postgres "$container" \
            bash -c "echo '$POSTGRES_PASSWORD' > /tmp/pgpwfile && \
                initdb \
                    -D /var/lib/postgresql/data \
                    --username=supabase_admin \
                    --pwfile=/tmp/pgpwfile \
                    --allow-group-access \
                    --locale-provider=icu \
                    --encoding=UTF-8 \
                    --icu-locale=en_US.UTF-8 && \
                rm /tmp/pgpwfile"

        log_info "Multigres: starting PostgreSQL (config at /etc/postgresql)..."
        docker exec -u postgres "$container" \
            pg_ctl start -D /var/lib/postgresql/data \
                -o "-c config_file=/etc/postgresql/postgresql.conf" \
                -w -t 60

        log_info "Multigres: running schema migrations..."
        docker exec \
            -e POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
            -e POSTGRES_DB="$POSTGRES_DB" \
            -e POSTGRES_HOST=/var/run/postgresql \
            -e POSTGRES_PORT=5432 \
            "$container" \
            sh /docker-entrypoint-initdb.d/migrate.sh
    }

    main() {
        local dockerfile=""
        local skip_build=false

        while [[ $# -gt 0 ]]; do
            case "$1" in
                -h|--help) print_help; exit 0 ;;
                --no-build) skip_build=true; shift ;;
                --keep) KEEP_CONTAINER=true; shift ;;
                --target) TARGET="$2"; shift; shift ;;
                -*) log_error "Unknown option: $1"; print_help; exit 1 ;;
                *) dockerfile="$1"; shift ;;
            esac
        done

        if [[ -z "$dockerfile" ]]; then
            log_error "Dockerfile argument required"
            print_help
            exit 1
        fi

        if [[ ! -f "$REPO_ROOT/$dockerfile" ]]; then
            log_error "Dockerfile not found: $REPO_ROOT/$dockerfile"
            exit 1
        fi

        read -r VERSION PORT <<< "$(get_version_info "$dockerfile")"

        IMAGE_TAG="pg-docker-test:''${VERSION}"
        CONTAINER_NAME="pg-test-''${VERSION}-$$"
        OUTPUT_DIR=$(mktemp -d)

        log_info "Testing $dockerfile (version: $VERSION, port: $PORT)"

        if [[ "$skip_build" != "true" ]]; then
            log_info "Building image from $dockerfile..."
            local target_arg=""
            if [[ -n "$TARGET" ]]; then
                target_arg="--target $TARGET"
            fi
            # shellcheck disable=SC2086
            if ! docker build -f "$REPO_ROOT/$dockerfile" $target_arg -t "$IMAGE_TAG" "$REPO_ROOT"; then
                log_error "Failed to build image"
                exit 1
            fi
        else
            log_info "Skipping build (--no-build)"
            if ! docker image inspect "$IMAGE_TAG" &>/dev/null; then
                log_error "Image $IMAGE_TAG not found. Run without --no-build first."
                exit 1
            fi
        fi

        # Set paths based on version
        case "$VERSION" in
            15)
                PSQL_PATH="${psql_15}/bin/psql"
                PG_ISREADY_PATH="${psql_15}/bin/pg_isready"
                ;;
            17|multigres-17)
                PSQL_PATH="${psql_17}/bin/psql"
                PG_ISREADY_PATH="${psql_17}/bin/pg_isready"
                ;;
            orioledb-17|multigres-orioledb-17)
                PSQL_PATH="${psql_orioledb-17}/bin/psql"
                PG_ISREADY_PATH="${psql_orioledb-17}/bin/pg_isready"
                ;;
        esac
        PG_REGRESS_PATH="${pg_regress}/bin/pg_regress"

        log_info "Using psql: $PSQL_PATH"
        log_info "Using pg_isready: $PG_ISREADY_PATH"
        log_info "Using pg_regress: $PG_REGRESS_PATH"

        log_info "Starting container $CONTAINER_NAME..."
        docker run -d \
            --name "$CONTAINER_NAME" \
            -e POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
            -p "$PORT:5432" \
            "$IMAGE_TAG"

        verify_user_ids "$CONTAINER_NAME"

        # Multigres images use "tail -f /dev/null" as their entrypoint — postgres must be
        # started manually before we can run tests against them.
        if [[ "$VERSION" == multigres-* ]]; then
            verify_pgctld_integration "$CONTAINER_NAME" "$VERSION"
            verify_init_sql_extension_point "$CONTAINER_NAME"
            start_multigres_postgres "$CONTAINER_NAME"
        fi

        if ! wait_for_postgres "localhost" "$PORT"; then
            log_error "Container logs:"
            docker logs "$CONTAINER_NAME"
            exit 1
        fi

        log_info "Starting HTTP mock server on host..."
        HTTP_MOCK_PORT=8880

        python3 "$HTTP_MOCK_SERVER" $HTTP_MOCK_PORT &
        HTTP_MOCK_PID=$!

        sleep 2
        if ! kill -0 "$HTTP_MOCK_PID" 2>/dev/null; then
            log_error "HTTP mock server failed to start"
            exit 1
        fi
        log_info "HTTP mock server started on host port $HTTP_MOCK_PORT (PID: $HTTP_MOCK_PID)"

        HTTP_MOCK_HOST="host.docker.internal"
        if [[ "$(uname)" == "Linux" ]]; then
            HTTP_MOCK_HOST=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}' "$CONTAINER_NAME")
        fi
        log_info "Container will access mock server at $HTTP_MOCK_HOST:$HTTP_MOCK_PORT"

        log_info "Creating test_config table..."
        PGPASSWORD="$POSTGRES_PASSWORD" "$PSQL_PATH" \
            -h localhost \
            -p "$PORT" \
            -U "$POSTGRES_USER" \
            -d "$POSTGRES_DB" \
            -c "CREATE TABLE IF NOT EXISTS test_config (key TEXT PRIMARY KEY, value TEXT);
                INSERT INTO test_config (key, value) VALUES ('http_mock_port', '$HTTP_MOCK_PORT')
                ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
                INSERT INTO test_config (key, value) VALUES ('http_mock_host', '$HTTP_MOCK_HOST')
                ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;"

        log_info "Collecting tests for version $VERSION..."
        TEST_LIST=()
        while IFS= read -r line; do
            TEST_LIST+=("$line")
        done < <(get_test_list "$VERSION")
        # Tests that list what every extension exposes need every extension installed, so they run after the prime files load.
        # The other tests start from a new project's state and create what they use.
        REGRESS_TESTS=()
        PRIME_TESTS=()
        for t in "''${TEST_LIST[@]}"; do
            if [[ "$t" == *_ext_interface || "$t" == security || "$t" == z_*_security ]]; then
                PRIME_TESTS+=("$t")
            else
                REGRESS_TESTS+=("$t")
            fi
        done
        log_info "Running ''${#REGRESS_TESTS[@]} tests, then ''${#PRIME_TESTS[@]} after the prime files load"

        log_info "Preparing test files..."
        PATCHED_TESTS_DIR="$OUTPUT_DIR/tests"
        cp -r "$TESTS_DIR" "$PATCHED_TESTS_DIR"

        for f in dblink.out pg_tle_dependencies.out pgmq.out vault.out; do
            if [[ -f "$PATCHED_TESTS_DIR/expected/$f" ]]; then
                # shellcheck disable=SC2016
                sed -i.bak \
                    -e 's/ "\$user"/ "\\$user"/g' \
                    -e 's/search_path            $/search_path             /' \
                    -e 's/^-----------------------------------$/------------------------------------/' \
                    "$PATCHED_TESTS_DIR/expected/$f"
                rm -f "$PATCHED_TESTS_DIR/expected/$f.bak"
            fi
        done
        if [[ -f "$PATCHED_TESTS_DIR/expected/roles.out" ]]; then
            # shellcheck disable=SC2016
            sed -i.bak \
                -e 's/\\"\$user\\"/\\"\\\\$user\\"/g' \
                "$PATCHED_TESTS_DIR/expected/roles.out"
            rm -f "$PATCHED_TESTS_DIR/expected/roles.out.bak"
        fi

        # Patch http.sql and http.out to use http_mock_host instead of localhost
        # This is needed because localhost inside container doesn't reach host's mock server
        if [[ -f "$PATCHED_TESTS_DIR/sql/http.sql" ]]; then
            sed -i.bak \
                -e "s@'http://localhost:'@'http://' || (SELECT value FROM test_config WHERE key = 'http_mock_host') || ':'@g" \
                "$PATCHED_TESTS_DIR/sql/http.sql"
            rm -f "$PATCHED_TESTS_DIR/sql/http.sql.bak"
        fi
        if [[ -f "$PATCHED_TESTS_DIR/expected/http.out" ]]; then
            sed -i.bak \
                -e "s@'http://localhost:'@'http://' || (SELECT value FROM test_config WHERE key = 'http_mock_host') || ':'@g" \
                "$PATCHED_TESTS_DIR/expected/http.out"
            rm -f "$PATCHED_TESTS_DIR/expected/http.out.bak"
        fi

        # Run pg_regress on the given tests, writing output under the given directory.
        run_pg_regress() {
            local outdir="$1"
            shift
            mkdir -p "$outdir"
            if ! PGPASSWORD="$POSTGRES_PASSWORD" "$PG_REGRESS_PATH" \
                --use-existing \
                --dbname="$POSTGRES_DB" \
                --inputdir="$PATCHED_TESTS_DIR" \
                --outputdir="$outdir" \
                --host=localhost \
                --port="$PORT" \
                --user="$POSTGRES_USER" \
                "$@" 2>&1; then
                log_error "FAIL: some tests failed"
                if [[ -f "$outdir/regression.diffs" ]]; then
                    echo ""
                    echo "=== regression.diffs ==="
                    cat "$outdir/regression.diffs"
                    echo "========================"
                fi
                exit 1
            fi
            log_info "''${GREEN}PASS: all $# tests passed''${NC}"
        }

        log_info "Running pg_regress..."
        run_pg_regress "$OUTPUT_DIR/regression_output" "''${REGRESS_TESTS[@]}"

        # The multigres variant bundles its own complete prime file (prime-multigres.sql), loaded as supabase_admin.
        # The standard variant loads prime.sql as postgres, and prime-superuser.sql as supabase_admin for the extensions excluded from supautils' privileged_extensions list.
        local prime_sql="$TESTS_DIR/prime.sql"
        local prime_role="postgres"
        local prime_superuser_sql="$TESTS_DIR/prime-superuser.sql"
        if [[ "$VERSION" == multigres-* ]]; then
            prime_sql="$TESTS_DIR/prime-multigres.sql"
            prime_role="$POSTGRES_USER"
            prime_superuser_sql=""
        fi

        log_info "Running $(basename "$prime_sql") as $prime_role to enable extensions..."
        if ! PGPASSWORD="$POSTGRES_PASSWORD" PGOPTIONS="-c role=$prime_role" "$PSQL_PATH" \
            -h localhost \
            -p "$PORT" \
            -U "$POSTGRES_USER" \
            -d "$POSTGRES_DB" \
            -v ON_ERROR_STOP=1 \
            -X \
            -f "$prime_sql" 2>&1; then
            log_error "Failed to run $(basename "$prime_sql")"
            exit 1
        fi

        if [[ -n "$prime_superuser_sql" ]]; then
            log_info "Running prime-superuser.sql for supautils-gated extensions..."
            if ! PGPASSWORD="$POSTGRES_PASSWORD" "$PSQL_PATH" \
                -h localhost \
                -p "$PORT" \
                -U "$POSTGRES_USER" \
                -d "$POSTGRES_DB" \
                -v ON_ERROR_STOP=1 \
                -X \
                -f "$prime_superuser_sql" 2>&1; then
                log_error "Failed to run prime-superuser.sql"
                exit 1
            fi
        fi

        if (( ''${#PRIME_TESTS[@]} > 0 )); then
            log_info "Running tests that need every extension..."
            run_pg_regress "$OUTPUT_DIR/prime_output" "''${PRIME_TESTS[@]}"
        fi

        if [[ "$KEEP_CONTAINER" == "true" ]]; then
            log_info "Container kept running: $CONTAINER_NAME (port $PORT)"
            log_info "Connect with: psql -h localhost -p $PORT -U $POSTGRES_USER $POSTGRES_DB"
        fi
    }

    main "$@"
  '';
}
