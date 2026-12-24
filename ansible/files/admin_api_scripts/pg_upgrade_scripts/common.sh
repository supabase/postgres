#! /usr/bin/env bash

# Common functions and variables used by
# prepare.sh, initiate.sh and complete.sh

#staging/prod
REPORTING_PROJECT_REF="ihmaxnjpcccasmrbkpvo"

REPORTING_CREDENTIALS_FILE="/root/upgrade-reporting-credentials"

REPORTING_ANON_KEY=""
if [ -f "$REPORTING_CREDENTIALS_FILE" ]; then
	REPORTING_ANON_KEY=$(cat "$REPORTING_CREDENTIALS_FILE")
fi

function log {
	echo "$(date -u '+%Y-%m-%d %H:%M:%S UTC') $*"
}

TIMERS_TO_DISABLE=(
	# apt-get update and unattended-upgrades contend for the dpkg lock that
	# initiate.sh needs, and can modify the system leading to unexpected behavior
	# at upgrade time.
	"apt-daily.timer"
	"apt-daily-upgrade.timer"
	# DO NOT add the supabase-admin-agent_salt timer to this set!
)

function unit_exists {
	systemctl cat "$1" >/dev/null 2>&1
}

# Runtime-mask (a /run/systemd symlink) rather than disable. Runtime masks
# should not persist across reboots, so a failure mid-upgrade will be easier to
# mop up with a reboot.
function disable_conflicting_timers {
	local rc=0 timer service
	for timer in "${TIMERS_TO_DISABLE[@]}"; do
		unit_exists "$timer" || continue
		systemctl is-enabled --quiet "$timer" 2>/dev/null || continue

		log "Masking $timer for the duration of the upgrade"
		systemctl mask --runtime --now "$timer" || rc=1

		service="${timer%.timer}.service"
		if unit_exists "$service"; then
			systemctl stop "$service" || rc=1
		fi
	done
	return $rc
}

function enable_conflicting_timers {
	local rc=0 timer state
	for timer in "${TIMERS_TO_DISABLE[@]}"; do
		state=$(systemctl is-enabled "$timer" 2>/dev/null || true)
		[ "$state" = "masked-runtime" ] || continue

		log "Unmasking $timer"
		systemctl unmask --runtime "$timer" || {
			rc=1
			continue
		}
		systemctl start "$timer" || rc=1
	done
	return $rc
}

# shellcheck disable=SC2120
# Arguments are passed in other files
function run_sql {
	psql -h localhost -U supabase_admin -d postgres "$@"
}

# TODO: Drop once all projects have been upgraded past 17.6.1.111, 15.14.1.111
#
# Old projects still have grant-access event triggers scoped to the tags
# their original seed used while the grant functions themselves (updated
# fleet-wide) only act on CREATE EXTENSION events.
#
# * issue_pg_graphql_access on CREATE FUNCTION before build 17.6.1.111 /
#   15.14.1.111
# * issue_pg_cron_access on CREATE SCHEMA before 15.1.0.130
#
# With this mismatch, recreating the extension never re-applies its wiring
# (graphql_public.graphql wrapper, cron grants). Rescope the triggers so
# the CREATE EXTENSION statements that re-enable the extensions after
# pg_upgrade fire them.
#
# Trigger definitions kept identical to migrations
# 20260421000001_rescope_pg_graphql_access_trigger.sql and
# 20231020085357_revoke_writes_on_cron_job_from_postgres.sql. This is a
# no-op on projects that already have the CREATE EXTENSION scope.
function rescope_extension_event_triggers {
	local sql
	sql=$(
		cat <<-'EOF'
			do $rescope$
			begin
			    if exists (
			        select 1
			        from pg_proc p
			        join pg_namespace n on p.pronamespace = n.oid
			        where n.nspname = 'extensions' and p.proname = 'grant_pg_graphql_access'
			    ) then
			        execute 'drop event trigger if exists issue_pg_graphql_access';
			        execute $q$
			            create event trigger issue_pg_graphql_access
			                on ddl_command_end
			                when tag in ('CREATE EXTENSION')
			                execute procedure extensions.grant_pg_graphql_access()
			        $q$;
			    end if;

			    if exists (
			        select 1
			        from pg_proc p
			        join pg_namespace n on p.pronamespace = n.oid
			        where n.nspname = 'extensions' and p.proname = 'grant_pg_cron_access'
			    ) then
			        execute 'drop event trigger if exists issue_pg_cron_access';
			        execute $q$
			            create event trigger issue_pg_cron_access
			                on ddl_command_end
			                when tag in ('CREATE EXTENSION')
			                execute procedure extensions.grant_pg_cron_access()
			        $q$;
			    end if;
			end $rescope$;
		EOF
	)
	run_sql -c "$sql"
}

# Wrap a db name in dbname='...' (escaping \ and ') so characters special to -d
# parsing (=, spaces, quotes) stay part of a literal name, not a conninfo fragment.
# psql parses a -d value containing '=' as a full conninfo string, so a customer
# database named e.g. `host=example.com dbname=postgres` would otherwise redirect
# this root-launched connection off-box.
function conninfo_for_db {
	local d="$1"
	d="${d//\\/\\\\}"
	d="${d//\'/\\\'}"
	printf "dbname='%s'" "$d"
}

# Filter (stdin -> stdout) hiding encrypted passwords. pg_upgrade logs contain
# the pg_dumpall --globals-only output, e.g.:
#   ALTER ROLE "x" WITH ... LOGIN PASSWORD 'SCRAM-SHA-256$4096:salt$stored:server';
# which becomes:
#   ALTER ROLE "x" WITH ... LOGIN PASSWORD 'REDACTED';
# A second rule masks any stray SCRAM verifier appearing outside a PASSWORD clause.
function redact_passwords {
	sed -E \
		-e "s/( [Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd] )'[^']*'/\1'REDACTED'/g" \
		-e "s/SCRAM-SHA-256\\\$[0-9]+:[A-Za-z0-9+\/=]+\\\$[A-Za-z0-9+\/=]+:[A-Za-z0-9+\/=]+/REDACTED/g"
}

# Append a pg_upgrade output file to a destination file (normally the script's
# log file, which ship_logs later POSTs in a single request).
#
# Usage: append_output_file <label> <file> <dest>
#
# To avoid edge cases where pg_upgrade log outputs are very big files, we want
# to truncate the bigger files, finding that the 200 first plus the 200 last
# lines are giving most probably the more usefull information.
#
# There a 3 cases where the file is empty, complete or truncated:
#   - empty file:      "<label>: <file> (empty)"
#   - up to 400 lines: "<label>: <file> (full content)"
#   - over 400 lines:  "<label>: <file> (truncated to head 400 + tail 400)"
function append_output_file {
	local label=$1 file=$2 dest=$3
	local max_lines=400 head_lines=200 tail_lines=200
	local nb_lines

	if [ ! -f "$file" ]; then
		return 0
	fi

	if [ ! -s "$file" ]; then
		log "${label}: ${file} (empty)"
		return 0
	fi

	nb_lines=$(wc -l <"$file" | tr -d ' ')

	if ((nb_lines <= max_lines)); then
		log "${label}: ${file} (full content)"
		redact_passwords <"$file" >>"$dest" 2>/dev/null || true
	else
		log "${label}: ${file} (truncated to head ${head_lines} + tail ${tail_lines})"
		{
			head -n "$head_lines" "$file"
			echo "[... file too big, truncated to first ${head_lines} lines + last ${tail_lines} lines ...]"
			tail -n "$tail_lines" "$file"
		} | redact_passwords >>"$dest" 2>/dev/null || true
	fi
}

# Dump on stdout the diagnostics explaining why PostgreSQL did not start:
# systemctl status, last 200 lines of journalctl, postgresql.log and
# postgresql.csv. Callers run with stdout going to their $LOG_FILE, so the
# output is shipped by ship_logs. Never fails (best effort), and passwords are
# redacted.
#
# Usage: log_postgres_start_diagnostics
function log_postgres_start_diagnostics {
	local n=200 f

	log "PostgreSQL failed to start: collecting diagnostics"

	log "--- systemctl status postgresql.service ---"
	systemctl status postgresql.service --no-pager --full 2>&1 | redact_passwords || true

	log "--- journalctl -xeu postgresql.service (last ${n} lines) ---"
	journalctl -xeu postgresql.service --no-pager -n "$n" 2>&1 | redact_passwords || true

	for f in /var/log/postgresql/postgresql.log /var/log/postgresql/postgresql.csv; do
		if [ -f "$f" ]; then
			log "--- ${f} (last ${n} lines) ---"
			tail -n "$n" "$f" 2>&1 | redact_passwords || true
		else
			log "--- ${f}: not found ---"
		fi
	done

	log "--- end of PostgreSQL diagnostics ---"
	return 0
}

function ship_logs {
	LOG_FILE=$1

	if [ -z "$REPORTING_ANON_KEY" ]; then
		log "No reporting key found. Skipping log upload."
		return 0
	fi

	if [ ! -f "$LOG_FILE" ]; then
		log "No log file found. Skipping log upload."
		return 0
	fi

	if [ ! -s "$LOG_FILE" ]; then
		log "Log file is empty. Skipping log upload."
		return 0
	fi

	HOSTNAME=$(hostname)
	DERIVED_REF="${HOSTNAME##*-}"

	# we only ship the last megabyte of the log file

	# redact again as a safety net: the log also holds the script's own stdout/stderr
	tail -c 1048576 "${LOG_FILE}" |
		redact_passwords |
		jq -Rs --arg ref "${DERIVED_REF}" --arg step completion '{ref: $ref, step: $step, content: .}' |
		curl -sf --max-time 60 -X POST "https://${REPORTING_PROJECT_REF}.supabase.co/rest/v1/error_logs" \
			-H "apikey: ${REPORTING_ANON_KEY}" \
			-H 'Content-type: application/json' \
			--data-binary @-
}

# Aborts if / has less than required_kb free. Nix realizes the new pg_upgrade
# store path onto / before the mounted data disk is touched, so a full root
# partition otherwise fails the upgrade mid-flight instead of at the start.
function check_free_space {
	local required_kb=$1
	local available_kb
	# -P forces POSIX single-line output; plain `df -k` wraps onto a second
	# line when the source device name is long, which would misalign NR==2.
	available_kb=$(df -Pk / | awk 'NR==2 {print $4}')

	if ! [[ $available_kb =~ ^[0-9]+$ ]]; then
		log "ERROR: could not determine free space on /; aborting upgrade."
		return 1
	fi

	if ((available_kb < required_kb)); then
		log "ERROR: only ${available_kb}KB free on / but ${required_kb}KB required; aborting upgrade."
		return 1
	fi
}

function retry {
	local retries=$1
	shift

	local count=0
	until "$@"; do
		exit=$?
		wait=$((2 ** (count + 1)))
		count=$((count + 1))
		if [ $count -lt "$retries" ]; then
			log "Command $* exited with code $exit, retrying..."
			sleep $wait
		else
			log "Command $* exited with code $exit, no more retries left."
			return $exit
		fi
	done
	return 0
}

CI_stop_postgres() {
	BINDIR=$(pg_config --bindir)
	ARG=${1:-""}

	if [ "$ARG" = "--new-bin" ]; then
		BINDIR="/tmp/pg_upgrade_bin/$PG_MAJOR_VERSION/bin"
	fi

	su postgres -c "$BINDIR/pg_ctl stop -o '-c config_file=/etc/postgresql/postgresql.conf' -l /tmp/postgres.log"
}

CI_start_postgres() {
	BINDIR=$(pg_config --bindir)
	ARG=${1:-""}

	if [ "$ARG" = "--new-bin" ]; then
		BINDIR="/tmp/pg_upgrade_bin/$PG_MAJOR_VERSION/bin"
	fi

	su postgres -c "$BINDIR/pg_ctl start -o '-c config_file=/etc/postgresql/postgresql.conf' -l /tmp/postgres.log"
}

swap_postgres_and_supabase_admin() {
	run_sql <<'EOSQL'
alter database postgres connection limit 0;
select pg_terminate_backend(pid) from pg_stat_activity where backend_type = 'client backend' and pid != pg_backend_pid();
EOSQL

	if [ -z "$IS_CI" ]; then
		retry 5 systemctl restart postgresql
	else
		CI_start_postgres ""
	fi

	retry 8 pg_isready -h localhost -U supabase_admin

	# Role names are cluster-wide but ownership, ACLs, default privileges and init
	# privileges live in each database's own catalogs. The roles are renamed (and the
	# shared catalogs fixed) only in the `postgres` pass; every other database is then
	# processed with the same SQL, after the rename. Its snapshot reads owners and ACLs
	# with the two names swapped back (pg_temp.pre_rename_*), so the restore code below
	# sees exactly what it would have seen before the rename.
	local swap_sql
	swap_sql=$(
		cat <<'EOSQL'
set statement_timeout = '600s';
-- superusers bypass datconnlimit, so clients may have reconnected to this database
set lock_timeout = '10s';
set swap.rename = :'swap_rename';
do $$ begin
  perform pg_terminate_backend(pid) from pg_stat_activity
  where datname = current_database() and backend_type = 'client backend' and pid <> pg_backend_pid();
end $$;
begin;

create function pg_temp.pre_rename_role(r name) returns name language sql as $f$
  select case
    when current_setting('swap.rename') = 'on' then r
    when r = 'postgres' then 'supabase_admin'
    when r = 'supabase_admin' then 'postgres'
    else r
  end::name
$f$;
create function pg_temp.pre_rename_acl(acl aclitem[]) returns text language sql as $f$
  -- grantees follow '{' or ',' and precede '='; grantors follow '/'. An element
  -- that mentions a role needing quotes is itself double-quoted, hence '"'.
  select case
    when current_setting('swap.rename') = 'on' then acl::text
    else regexp_replace(regexp_replace(regexp_replace(acl::text,
      '([{,/"])supabase_admin(?=[=/,}"])', '\1#SA#', 'g'),
      '([{,/"])postgres(?=[=/,}"])', '\1supabase_admin', 'g'),
      '#SA#', 'postgres', 'g')
  end
$f$;

create role supabase_tmp superuser;
set session authorization supabase_tmp;

-- to handle snowflakes that happened in the past
do $$
begin
  if current_setting('swap.rename') = 'on' then
    revoke supabase_admin from authenticator;
  end if;
end
$$;

do $$
begin
  if exists (select from pg_extension where extname = 'timescaledb') then
    execute(format('select %s.timescaledb_pre_restore()', (select pronamespace::regnamespace from pg_proc where proname = 'timescaledb_pre_restore')));
  end if;
end
$$;

do $$
declare
  postgres_rolpassword text := (select rolpassword from pg_authid where rolname = 'postgres');
  supabase_admin_rolpassword text := (select rolpassword from pg_authid where rolname = 'supabase_admin');
  role_settings jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('database', d.datname, 'role', a.rolname, 'configs', s.setconfig)), '{}')
    from pg_db_role_setting s
    left join pg_database d on d.oid = s.setdatabase
    join pg_authid a on a.oid = s.setrole
    where a.rolname in ('postgres', 'supabase_admin')
  );
  event_triggers jsonb[] := (select coalesce(array_agg(jsonb_build_object('name', evtname)), '{}') from pg_event_trigger where pg_temp.pre_rename_role(pg_get_userbyid(evtowner)) = 'postgres');
  user_mappings jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('oid', um.oid, 'role', pg_temp.pre_rename_role(a.rolname), 'server', s.srvname, 'options', um.umoptions)), '{}')
    from pg_user_mapping um
    join pg_authid a on a.oid = um.umuser
    join pg_foreign_server s on s.oid = um.umserver
    where a.rolname in ('postgres', 'supabase_admin')
  );
  -- Objects can have initial privileges either by having those privileges set
  -- when the system is initialized (by initdb) or when the object is created
  -- during a CREATE EXTENSION and the extension script sets initial
  -- privileges using the GRANT system. (https://www.postgresql.org/docs/current/catalog-pg-init-privs.html)
  -- We only care about swapping init_privs for extensions.
  init_privs jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('objoid', objoid, 'classoid', classoid, 'initprivs', pg_temp.pre_rename_acl(initprivs))), '{}')
    from pg_init_privs
    where privtype = 'e'
  );
  default_acls jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('oid', d.oid, 'role', pg_temp.pre_rename_role(a.rolname), 'schema', n.nspname, 'objtype', d.defaclobjtype, 'acl', pg_temp.pre_rename_acl(defaclacl))), '{}')
    from pg_default_acl d
    join pg_authid a on a.oid = d.defaclrole
    left join pg_namespace n on n.oid = d.defaclnamespace
  );
  schemas jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('oid', n.oid, 'owner', pg_temp.pre_rename_role(a.rolname), 'acl', pg_temp.pre_rename_acl(nspacl))), '{}')
    from pg_namespace n
    join pg_authid a on a.oid = n.nspowner
    where true
      and n.nspname != 'information_schema'
      and not starts_with(n.nspname, 'pg_')
  );
  types jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('oid', t.oid, 'owner', pg_temp.pre_rename_role(a.rolname), 'acl', pg_temp.pre_rename_acl(t.typacl))), '{}')
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    join pg_authid a on a.oid = t.typowner
    where true
      and n.nspname != 'information_schema'
      and not starts_with(n.nspname, 'pg_')
      and (
        t.typrelid = 0
        or (
          select
            c.relkind = 'c'
          from
            pg_class c
          where
            c.oid = t.typrelid
        )
      )
      and not exists (
        select
        from
          pg_type el
        where
          el.oid = t.typelem
          and el.typarray = t.oid
      )
  );
  functions jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('oid', p.oid, 'owner', pg_temp.pre_rename_role(a.rolname), 'kind', p.prokind, 'acl', pg_temp.pre_rename_acl(p.proacl))), '{}')
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    join pg_authid a on a.oid = p.proowner
    where true
      and n.nspname != 'information_schema'
      and not starts_with(n.nspname, 'pg_')
  );
  relations jsonb[] := (
    select coalesce(array_agg(jsonb_build_object('oid', c.oid, 'owner', pg_temp.pre_rename_role(a.rolname), 'acl', pg_temp.pre_rename_acl(c.relacl))), '{}')
    from (
      -- Sequences must appear after tables, so we order by relkind
      select * from pg_class order by relkind desc
    ) c
    join pg_namespace n on n.oid = c.relnamespace
    join pg_authid a on a.oid = c.relowner
    where true
      and n.nspname != 'information_schema'
      and not starts_with(n.nspname, 'pg_')
      and c.relkind not in ('c', 'i', 'I')
  );
  rec record;
  obj jsonb;
begin
  set local search_path = '';

  if exists (select from pg_event_trigger where evtname = 'pgsodium_trg_mask_update') then
    alter event trigger pgsodium_trg_mask_update disable;
  end if;

  -- cluster-wide catalogs: roles, memberships, passwords, settings
  if current_setting('swap.rename') = 'on' then
  alter role postgres rename to supabase_admin_;
  alter role supabase_admin rename to postgres;
  alter role supabase_admin_ rename to supabase_admin;

  -- role grants
  for rec in
    select * from pg_auth_members
  loop
    execute(format('revoke %s from %s;', rec.roleid::regrole, rec.member::regrole));
    execute(format(
      'grant %s to %s %s granted by %s;',
      case
        when rec.roleid = 'postgres'::regrole then 'supabase_admin'
        when rec.roleid = 'supabase_admin'::regrole then 'postgres'
        else rec.roleid::regrole
      end,
      case
        when rec.member = 'postgres'::regrole then 'supabase_admin'
        when rec.member = 'supabase_admin'::regrole then 'postgres'
        else rec.member::regrole
      end,
      case
        when rec.admin_option then 'with admin option'
        else ''
      end,
      case
        when rec.grantor = 'postgres'::regrole then 'supabase_admin'
        when rec.grantor = 'supabase_admin'::regrole then 'postgres'
        else rec.grantor::regrole
      end
    ));
  end loop;

  -- role passwords
  execute(format('alter role postgres password %L;', postgres_rolpassword));
  execute(format('alter role supabase_admin password %L;', supabase_admin_rolpassword));

  -- role settings
  foreach obj in array role_settings
  loop
    execute(format('alter role %I %s reset all',
                   case when obj->>'role' = 'postgres' then 'supabase_admin' else 'postgres' end,
                   case when obj->>'database' is null then '' else format('in database %I', obj->>'database') end
    ));
  end loop;
  foreach obj in array role_settings
  loop
    for rec in
      select split_part(value, '=', 1) as key, substr(value, strpos(value, '=') + 1) as value
      from jsonb_array_elements_text(obj->'configs')
    loop
      execute(format('alter role %I %s set %I to %s',
                     obj->>'role',
                     case when obj->>'database' is null then '' else format('in database %I', obj->>'database') end,
                     rec.key,
                     -- https://github.com/postgres/postgres/blob/70d1c664f4376fd3499e3b0c6888cf39b65d722b/src/bin/pg_dump/dumputils.c#L861
                     case
                       when rec.key in ('local_preload_libraries', 'search_path', 'session_preload_libraries', 'shared_preload_libraries', 'temp_tablespaces', 'unix_socket_directories')
                         then rec.value
                       else quote_literal(rec.value)
                     end
      ));
    end loop;
  end loop;
  end if;

  -- per-database from here on. In non-postgres databases this also moves the
  -- databases (shared objects) to supabase_admin; the databases loop below sets
  -- them back to postgres.
  reassign owned by postgres to supabase_admin;

  -- databases
  for rec in
    select * from pg_database where datname not in ('template0')
  loop
    execute(format('alter database %I owner to postgres;', rec.datname));
  end loop;

  -- event triggers
  foreach obj in array event_triggers
  loop
    execute(format('alter event trigger %I owner to postgres;', obj->>'name'));
  end loop;

  -- publications
  for rec in
    select * from pg_publication
  loop
    execute(format('alter publication %I owner to postgres;', rec.pubname));
  end loop;

  -- FDWs
  for rec in
    select * from pg_foreign_data_wrapper
  loop
    execute(format('alter foreign data wrapper %I owner to postgres;', rec.fdwname));
  end loop;

  -- foreign servers
  for rec in
    select * from pg_foreign_server
  loop
    execute(format('alter server %I owner to postgres;', rec.srvname));
  end loop;

  -- user mappings
  foreach obj in array user_mappings
  loop
    execute(format('drop user mapping for %I server %I', case when obj->>'role' = 'postgres' then 'supabase_admin' else 'postgres' end, obj->>'server'));
  end loop;
  foreach obj in array user_mappings
  loop
    execute(format('create user mapping for %I server %I', obj->>'role', obj->>'server'));
    for rec in
      select split_part(value, '=', 1) as key, substr(value, strpos(value, '=') + 1) as value
      from jsonb_array_elements_text(obj->'options')
    loop
      execute(format('alter user mapping for %I server %I options (%I %L)', obj->>'role', obj->>'server', rec.key, rec.value));
    end loop;
  end loop;

  -- init privs
  foreach obj in array init_privs
  loop
    -- We need to modify system catalog directly here because there's no ALTER INIT PRIVILEGES.
    update pg_init_privs set initprivs = (obj->>'initprivs')::aclitem[] where objoid = (obj->>'objoid')::oid and classoid = (obj->>'classoid')::oid;
  end loop;

  -- default acls
  foreach obj in array default_acls
  loop
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
    loop
      if obj->>'role' in ('postgres', 'supabase_admin') or rec.grantee::regrole in ('postgres', 'supabase_admin') then
        execute(format('alter default privileges for role %I %s revoke %s on %s from %s'
                     , case when obj->>'role' = 'postgres' then 'supabase_admin'
                            when obj->>'role' = 'supabase_admin' then 'postgres'
                            else obj->>'role'
                       end
                     , case when obj->>'schema' is null then ''
                            else format('in schema %I', obj->>'schema')
                       end
                     , rec.privilege_type
                     , case when obj->>'objtype' = 'r' then 'tables'
                            when obj->>'objtype' = 'S' then 'sequences'
                            when obj->>'objtype' = 'f' then 'functions'
                            when obj->>'objtype' = 'T' then 'types'
                            when obj->>'objtype' = 'n' then 'schemas'
                       end
                     , case when rec.grantee = 'postgres'::regrole then 'supabase_admin'
                            when rec.grantee = 'supabase_admin'::regrole then 'postgres'
                            when rec.grantee = 0 then 'public'
                            else rec.grantee::regrole::text
                       end
                     ));
      end if;
    end loop;
  end loop;

  foreach obj in array default_acls
  loop
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
    loop
      if obj->>'role' in ('postgres', 'supabase_admin') or rec.grantee::regrole in ('postgres', 'supabase_admin') then
        execute(format('alter default privileges for role %I %s grant %s on %s to %s %s'
                     , obj->>'role'
                     , case when obj->>'schema' is null then ''
                            else format('in schema %I', obj->>'schema')
                       end
                     , rec.privilege_type
                     , case when obj->>'objtype' = 'r' then 'tables'
                            when obj->>'objtype' = 'S' then 'sequences'
                            when obj->>'objtype' = 'f' then 'functions'
                            when obj->>'objtype' = 'T' then 'types'
                            when obj->>'objtype' = 'n' then 'schemas'
                       end
                     , case when rec.grantee = 0 then 'public' else rec.grantee::regrole::text end
                     , case when rec.is_grantable then 'with grant option' else '' end
                     ));
      end if;
    end loop;
  end loop;

  -- schemas
  foreach obj in array schemas
  loop
    if obj->>'owner' = 'postgres' then
      execute(format('alter schema %s owner to postgres;', (obj->>'oid')::regnamespace));
    end if;
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('revoke %s on schema %s from %I', rec.privilege_type, (obj->>'oid')::regnamespace, case when rec.grantee = 'postgres'::regrole then 'supabase_admin' else 'postgres' end));
    end loop;
  end loop;
  foreach obj in array schemas
  loop
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('grant %s on schema %s to %s %s', rec.privilege_type, (obj->>'oid')::regnamespace, rec.grantee::regrole, case when rec.is_grantable then 'with grant option' else '' end));
    end loop;
  end loop;

  -- types
  foreach obj in array types
  loop
    if obj->>'owner' = 'postgres' then
      execute(format('alter type %s owner to postgres;', (obj->>'oid')::regtype));
    end if;
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('revoke %s on type %s from %I', rec.privilege_type, (obj->>'oid')::regtype, case when rec.grantee = 'postgres'::regrole then 'supabase_admin' else 'postgres' end));
    end loop;
  end loop;
  foreach obj in array types
  loop
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('grant %s on type %s to %s %s', rec.privilege_type, (obj->>'oid')::regtype, rec.grantee::regrole, case when rec.is_grantable then 'with grant option' else '' end));
    end loop;
  end loop;

  -- functions
  foreach obj in array functions
  loop
    if obj->>'owner' = 'postgres' then
      execute(format('alter %s %s(%s) owner to postgres;'
                     , case when obj->>'kind' = 'p' then 'procedure' else 'function' end
                     , (obj->>'oid')::regproc
                     , pg_get_function_identity_arguments((obj->>'oid')::regproc)));
    end if;
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('revoke %s on %s %s(%s) from %I'
          , rec.privilege_type
          , case
              when obj->>'kind' = 'p' then 'procedure'
              else 'function'
            end
          , (obj->>'oid')::regproc
          , pg_get_function_identity_arguments((obj->>'oid')::regproc)
          , case when rec.grantee = 'postgres'::regrole then 'supabase_admin' else 'postgres' end
          ));
    end loop;
  end loop;
  foreach obj in array functions
  loop
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('grant %s on %s %s(%s) to %s %s'
          , rec.privilege_type
          , case
              when obj->>'kind' = 'p' then 'procedure'
              else 'function'
            end
          , (obj->>'oid')::regproc
          , pg_get_function_identity_arguments((obj->>'oid')::regproc)
          , rec.grantee::regrole
          , case when rec.is_grantable then 'with grant option' else '' end
          ));
    end loop;
  end loop;

  -- relations
  foreach obj in array relations
  loop
    -- obj->>'oid' (text) needs to be casted to oid first for some reason

    if obj->>'owner' = 'postgres' then
      execute(format('alter table %s owner to postgres;', (obj->>'oid')::oid::regclass));
    end if;
    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('revoke %s on table %s from %I', rec.privilege_type, (obj->>'oid')::oid::regclass, case when rec.grantee = 'postgres'::regrole then 'supabase_admin' else 'postgres' end));
    end loop;
  end loop;
  foreach obj in array relations
  loop
    -- obj->>'oid' (text) needs to be casted to oid first for some reason

    for rec in
      select grantor, grantee, privilege_type, is_grantable
      from aclexplode((obj->>'acl')::aclitem[])
      where grantee::regrole in ('postgres', 'supabase_admin')
    loop
      execute(format('grant %s on table %s to %s %s', rec.privilege_type, (obj->>'oid')::oid::regclass, rec.grantee::regrole, case when rec.is_grantable then 'with grant option' else '' end));
    end loop;
  end loop;

  if exists (select from pg_event_trigger where evtname = 'pgsodium_trg_mask_update') then
    alter event trigger pgsodium_trg_mask_update enable;
  end if;
end
$$;

do $$
begin
  if exists (select from pg_extension where extname = 'timescaledb') then
    execute(format('select %s.timescaledb_post_restore()', (select pronamespace::regnamespace from pg_proc where proname = 'timescaledb_post_restore')));
  end if;
end
$$;

alter database postgres connection limit -1;

-- #incident-2024-09-12-project-upgrades-are-temporarily-disabled
do $$
begin
  if exists (select from pg_authid where rolname = 'pg_read_all_data') then
    execute('grant pg_read_all_data to postgres');
  end if;
end
$$;
grant pg_signal_backend to postgres;

set session authorization supabase_admin;
drop role supabase_tmp;
:swap_end;
EOSQL
	)

	local dbs db
	# No datallowconn filter: pg_upgrade rejects such databases anyway, so let the
	# dry run fail on them before anything is committed.
	dbs=$(run_sql -X -A -t -c "select datname from pg_database where datname not in ('postgres', 'template0') order by datname") || return 1

	# Dry run: rename and fix each database inside a transaction that rolls back, so
	# a database that cannot be fixed aborts the upgrade before anything is committed.
	# Once the postgres pass commits, a re-run of initiate.sh skips the swap entirely.
	while IFS= read -r db; do
		[ -z "$db" ] && continue
		run_swap_sql "$db" on rollback || {
			log "ERROR: role swap dry run failed in database $db; nothing committed"
			return 1
		}
	done <<<"$dbs"

	run_swap_sql postgres on commit || return 1

	while IFS= read -r db; do
		[ -z "$db" ] && continue
		log "8.2. Fixing postgres/supabase_admin ownership in database: $db"
		retry 3 run_swap_sql "$db" off commit || {
			log "ERROR: roles already renamed; database $db and the ones after it in this list still need the swap: $(tr '\n' ' ' <<<"$dbs")"
			return 1
		}
	done <<<"$dbs"
}

# Usage: run_swap_sql <db> <rename: on|off> <end: commit|rollback>
# Reads swap_sql from the caller. The here-string lives here, not on the retry
# line, so every retry attempt re-sends the SQL instead of an empty stdin.
function run_swap_sql {
	run_sql -q -v ON_ERROR_STOP=1 -v swap_rename="$2" -v swap_end="$3" -d "$(conninfo_for_db "$1")" <<<"$swap_sql"
}
