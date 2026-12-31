#! /usr/bin/env bash

## This script is run on the old (source) instance, mounting the data disk
## of the newly launched instance, disabling extensions containing regtypes,
## and running pg_upgrade.
## It reports the current status of the upgrade process to /tmp/pg-upgrade-status,
## which can then be subsequently checked through check.sh.

# Extensions to disable before running pg_upgrade.
# Running an upgrade with these extensions enabled will result in errors due to
# them depending on regtypes referencing system OIDs or outdated library files.
# Never add "orioledb" here: DROP EXTENSION ... CASCADE would drop every
# OrioleDB table, see `handle_extensions` below.
EXTENSIONS_TO_DISABLE=(
	"amcheck" # avoids leaving 1.4-only functions ungranted after the version bump
	"pg_backtrace"
	"pg_graphql"
	"pg_stat_monitor"
	"plpgsql_check" # old versioned library clashes with the preloaded new one
)

PG14_EXTENSIONS_TO_DISABLE=(
	"wrappers"
	"pgrouting"
)

PG13_EXTENSIONS_TO_DISABLE=(
	"pgrouting"
)

set -eEuo pipefail

SCRIPT_DIR=$(dirname -- "$0")

# Each attempt overwrites the log. Failed attempts are shipped before the retry.
LOG_FILE="/var/log/pg-upgrade-initiate.log"
touch "$LOG_FILE"
chmod 640 "$LOG_FILE"

IS_CI=${IS_CI:-}
IS_LOCAL_UPGRADE=${IS_LOCAL_UPGRADE:-}

# Truncate once (each attempt overwrites the log), then always append so the
# foreground and the background job never fight over file offsets.
: >"$LOG_FILE"

# From here on, everything written to stdout/stderr (log messages, but also
# errors from systemctl, install, sync, etc.) is written to the log file.
if [ -z "$IS_CI" ] && [ -z "$IS_LOCAL_UPGRADE" ]; then
	# Background (production) mode: nobody reads the console.
	exec >>"$LOG_FILE" 2>&1
else
	# Foreground CI / local mode: keep diagnostics on the console as well.
	exec > >(tee -a "$LOG_FILE") 2>&1
fi

# Minimal fallback so that "log" exists even if common.sh cannot be sourced.
# common.sh redefines it with the real implementation.
# shellcheck disable=SC2329
log() { echo "$(date -u '+%Y-%m-%d %H:%M:%S UTC') $*"; }

# Source the shared helpers (log and ship_logs functions)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/common.sh" || {
	log "cannot source $SCRIPT_DIR/common.sh"
	exit 1
}

IS_NIX_UPGRADE=${IS_NIX_UPGRADE:-}
IS_NIX_BASED_SYSTEM="false"

PGVERSION=$1
POSTGRES_SHARE_DIR="/usr/share/postgresql/${PGVERSION}"
MOUNT_POINT="/data_migration"

POST_UPGRADE_EXTENSION_SCRIPT="/tmp/pg_upgrade/pg_upgrade_extensions.sql"
POST_UPGRADE_POSTGRES_PERMS_SCRIPT="/tmp/pg_upgrade/pg_upgrade_postgres_perms.sql"
OLD_PGVERSION=$(run_sql -A -t -c "SHOW server_version;")

# Skip locale settings if both versions are PostgreSQL 16+
if ! [[ ${OLD_PGVERSION%%.*} -ge 16 && ${PGVERSION%%.*} -ge 16 ]]; then
	SERVER_LC_COLLATE=$(run_sql -A -t -c "SHOW lc_collate;")
	SERVER_LC_CTYPE=$(run_sql -A -t -c "SHOW lc_ctype;")
fi

SERVER_ENCODING=$(run_sql -A -t -c "SHOW server_encoding;")

POSTGRES_CONFIG_PATH="/etc/postgresql/postgresql.conf"
PGBINOLD="/usr/lib/postgresql/bin"

PG_UPGRADE_BIN_DIR="/tmp/pg_upgrade_bin/$PGVERSION"
NIX_INSTALLER_PATH="/tmp/persistent/nix-installer"
NIX_INSTALLER_PACKAGE_PATH="$NIX_INSTALLER_PATH.tar.gz"
NIX_VERSION="2.35.3"
NIX_OFFICIAL_INSTALLER_SHA256="69d0fe8fba8fe88f94c98b09964691ac9950abc7ecbf2ba861dc0533cfd901e9"

if [ -L "$PGBINOLD/pg_upgrade" ]; then
	BINARY_PATH=$(readlink -f "$PGBINOLD/pg_upgrade")
	if [[ $BINARY_PATH == *"nix"* ]]; then
		IS_NIX_BASED_SYSTEM="true"
	fi
fi

# If upgrading from older major PG versions, disable specific extensions
if [[ $OLD_PGVERSION =~ ^14.* ]]; then
	EXTENSIONS_TO_DISABLE+=("${PG14_EXTENSIONS_TO_DISABLE[@]}")
elif [[ $OLD_PGVERSION =~ ^13.* ]]; then
	EXTENSIONS_TO_DISABLE+=("${PG13_EXTENSIONS_TO_DISABLE[@]}")
elif [[ $OLD_PGVERSION =~ ^12.* ]]; then
	POSTGRES_CONFIG_PATH="/etc/postgresql/12/main/postgresql.conf"
	PGBINOLD="/usr/lib/postgresql/12/bin"
fi

if [ -n "$IS_CI" ]; then
	PGBINOLD="$(pg_config --bindir)"
	log "Running in CI mode; using pg_config bindir: $PGBINOLD"
	log "PGVERSION: $PGVERSION"
fi

OLD_BOOTSTRAP_USER=$(run_sql -A -t -c "select rolname from pg_authid where oid = 10;")

# shellcheck disable=SC1091
source "$SCRIPT_DIR/start_guard.sh"

CLEANUP_STARTED=""

cleanup() {
	CLEANUP_STARTED=1
	UPGRADE_STATUS=${1:-"failed"}
	EXIT_CODE=${?:-0}

	if [ "$UPGRADE_STATUS" = "failed" ]; then
		EXIT_CODE=1
	fi

	if [ "$UPGRADE_STATUS" = "failed" ]; then
		log "Upgrade job failed. Cleaning up and exiting."
	fi

	if [ -z "$IS_CI" ] && [ -z "$IS_LOCAL_UPGRADE" ]; then
		# Restore timers before anything below: nearly every later step (chown,
		# bare retry postgres restart, SQL) can fail under set -e and kill this
		# trap mid-way, and the restore must not sit behind that. Warn-only for
		# the same reason — aborting here would also leave the status file
		# stuck at "running".
		enable_conflicting_timers || log "WARNING: failed to re-enable one or more timers; check 'systemctl list-timers --all' on this host"
	fi

	# Put the old share dir back before the start block is lifted, so a start that
	# slips in right after it cannot see the new version's files.
	if [ -L "$POSTGRES_SHARE_DIR" ]; then
		rm "$POSTGRES_SHARE_DIR" || log "WARNING: failed to remove the postgres share symlink"

		if [ -f "${POSTGRES_SHARE_DIR}.bak" ]; then
			mv "${POSTGRES_SHARE_DIR}.bak" "$POSTGRES_SHARE_DIR" || log "WARNING: failed to restore the postgres share directory"
		fi

		if [ -d "${POSTGRES_SHARE_DIR}.bak" ]; then
			mv "${POSTGRES_SHARE_DIR}.bak" "$POSTGRES_SHARE_DIR" || log "WARNING: failed to restore the postgres share directory"
		fi
	fi

	# Same reasoning as the timers: lift the start block before anything else that
	# can fail under set -e, or the restart below would be refused.
	unblock_postgres_start || log "WARNING: failed to lift the postgres start block; check /run/systemd/system/postgresql.service.d"

	if [ -d "${MOUNT_POINT}/pgdata/pg_upgrade_output.d/" ]; then
		log "Copying pg_upgrade output to /var/log"

		# Previous (failed) attempts may have left their timestamped directories in
		# /var/log: archive them in pg_upgrade_output.d.previous/<timestamp>/ (never
		# deleted) so that only this attempt's output is read below.
		PG_UPGRADE_OUTPUT_DIR="/var/log/pg_upgrade_output.d"
		PG_UPGRADE_PREVIOUS_DIR="${PG_UPGRADE_OUTPUT_DIR}.previous"
		LAST_ARCHIVED_DIR=""

		if [ -d "$PG_UPGRADE_OUTPUT_DIR" ]; then
			mkdir -p "$PG_UPGRADE_PREVIOUS_DIR" || true

			# The glob is sorted and the names are timestamps: the last directory
			# archived is the most recent previous attempt.
			for dir in "$PG_UPGRADE_OUTPUT_DIR"/*/; do
				if [ -d "$dir" ]; then
					dir="${dir%/}"
					dest="$PG_UPGRADE_PREVIOUS_DIR/${dir##*/}"
					# never nest into / overwrite an already archived directory
					if [ -e "$dest" ]; then
						dest="${dest}.$(date +%s)"
					fi
					# fall back to copy + remove if a plain mv fails
					if mv "$dir" "$dest" 2>/dev/null || { cp -a "$dir" "$dest" && rm -rf "$dir"; }; then
						LAST_ARCHIVED_DIR="$dest"
					else
						log "WARNING: failed to archive $dir to $dest"
					fi
				fi
			done

			# *.txt files at the root of pg_upgrade_output.d come from a previous
			# attempt: attach them to the most recent archived timestamp directory
			# (or to a dedicated dated directory if there is none, never to the
			# root of the archive).
			if [ -z "$LAST_ARCHIVED_DIR" ]; then
				LAST_ARCHIVED_DIR="$PG_UPGRADE_PREVIOUS_DIR/unknown-$(date +%s)"
				mkdir -p "$LAST_ARCHIVED_DIR" || true
			fi
			for file in "$PG_UPGRADE_OUTPUT_DIR"/*.txt; do
				if [ -f "$file" ]; then
					mv "$file" "$LAST_ARCHIVED_DIR/" || log "WARNING: failed to archive $file"
				fi
			done
		fi

		# Names of this attempt's timestamp directories: only these are read below,
		# even if an older directory could not be archived and is still in place.
		CURRENT_ATTEMPT_DIRS=()
		for dir in "${MOUNT_POINT}"/pgdata/pg_upgrade_output.d/*/; do
			if [ -d "$dir" ]; then
				dir="${dir%/}"
				CURRENT_ATTEMPT_DIRS+=("${dir##*/}")
			fi
		done

		cp -R "${MOUNT_POINT}/pgdata/pg_upgrade_output.d/" /var/log/ || true
		chown -R postgres:postgres /var/log/pg_upgrade_output.d/ || true
		chmod -R 0750 /var/log/pg_upgrade_output.d/ || true

		# Layout: pg_upgrade_output.d/<timestamp>/{log,dump}/<files>. Only log/ is
		# appended (dump/ holds the schema dumps: large and not useful in the log).

		for name in "${CURRENT_ATTEMPT_DIRS[@]}"; do
			for file in "/var/log/pg_upgrade_output.d/$name"/log/*; do
				append_output_file "pg_upgrade_output log file" "$file" "$LOG_FILE"
			done
		done

		# Layout: pg_upgrade_output.d/<timestamp>/*txt. Special checks during
		# pg_upgrade will create special TXT files at the root of this directory
		# adding them since this is useful for debugging too

		for name in "${CURRENT_ATTEMPT_DIRS[@]}"; do
			for file in "/var/log/pg_upgrade_output.d/$name"/*.txt; do
				append_output_file "pg_upgrade_output report filename" "$file" "$LOG_FILE"
			done
		done

		log "end of pg_upgrade outputs"

	fi

	log "Restarting postgresql"
	if [ -z "$IS_CI" ]; then
		systemctl enable postgresql
		retry 5 systemctl restart postgresql
	else
		CI_start_postgres
	fi

	retry 8 pg_isready -h localhost -U supabase_admin

	log "Re-enabling extensions"
	if [ -f $POST_UPGRADE_EXTENSION_SCRIPT ]; then
		retry 5 run_sql -f $POST_UPGRADE_EXTENSION_SCRIPT
	fi

	log "Removing SUPERUSER grant from postgres"
	retry 5 run_sql -c "ALTER USER postgres WITH NOSUPERUSER;"

	log "Resetting postgres database connection limit"
	retry 5 run_sql -c "ALTER DATABASE postgres CONNECTION LIMIT -1;"

	log "Making sure postgres still has access to pg_shadow"
	cat <<EOF >>$POST_UPGRADE_POSTGRES_PERMS_SCRIPT
DO \$\$
begin
  if exists (select from pg_authid where rolname = 'pg_read_all_data') then
    execute('grant pg_read_all_data to postgres');
  end if;
end
\$\$;
grant pg_signal_backend to postgres;
EOF

	if [ -f $POST_UPGRADE_POSTGRES_PERMS_SCRIPT ]; then
		retry 5 run_sql -f $POST_UPGRADE_POSTGRES_PERMS_SCRIPT
	fi

	if [ -z "$IS_CI" ] && [ -z "$IS_LOCAL_UPGRADE" ]; then
		log "Unmounting data disk from ${MOUNT_POINT}"
		# check_free_space (and other pre-mount failures) can trigger this trap before
		# $MOUNT_POINT is ever mounted. Without || true, set -e aborts cleanup() right here
		# under retry's non-zero exit, so UPGRADE_STATUS is never written and the status file
		# is stuck at "running" forever instead of reporting the real failure.
		retry 3 umount $MOUNT_POINT || true
	fi
	echo "$UPGRADE_STATUS" >/tmp/pg-upgrade-status

	if [ -z "$IS_CI" ]; then
		exit "$EXIT_CODE"
	else
		log "CI run complete with code ${EXIT_CODE}. Exiting."
		exit "$EXIT_CODE"
	fi
}

# EXIT trap: any exit that did not go through cleanup() (set -u abort, TERM/INT)
# still restores the source, since step 9 left it stopped and disabled. If
# cleanup() already ran (or died part way under set -e), only make sure the
# start block is gone.
on_exit() {
	local exit_code=$?
	trap - ERR
	set +e
	if [ -z "$CLEANUP_STARTED" ]; then
		(
			trap - ERR EXIT
			set -e
			cleanup failed
		)
		if [ "$exit_code" -eq 0 ]; then
			exit_code=1
		fi
	fi
	unblock_postgres_start || log "WARNING: failed to lift the postgres start block; check /run/systemd/system/postgresql.service.d"

	# ship $LOG_FILE content to reporting project (see common.sh)
	ship_logs "$LOG_FILE" || true

	exit "$exit_code"
}

function handle_extensions {
	local extension
	for extension in "${EXTENSIONS_TO_DISABLE[@]}"; do
		if [ "$extension" = "orioledb" ]; then
			log "ERROR: orioledb must never be in EXTENSIONS_TO_DISABLE: DROP EXTENSION ... CASCADE would drop every OrioleDB table"
			false # not exit: let the ERR trap run cleanup
		fi
	done

	if [ -z "$IS_CI" ]; then
		retry 5 systemctl restart postgresql
	else
		CI_start_postgres
	fi

	retry 8 pg_isready -h localhost -U supabase_admin

	rm -f $POST_UPGRADE_EXTENSION_SCRIPT
	touch $POST_UPGRADE_EXTENSION_SCRIPT

	PASSWORD_ENCRYPTION_SETTING=$(run_sql -A -t -c "SHOW password_encryption;")
	if [ "$PASSWORD_ENCRYPTION_SETTING" = "md5" ]; then
		echo "ALTER SYSTEM SET password_encryption = 'md5';" >>$POST_UPGRADE_EXTENSION_SCRIPT
	fi

	cat <<EOF >>$POST_UPGRADE_EXTENSION_SCRIPT
ALTER SYSTEM SET jit = off;
SELECT pg_reload_conf();
EOF

	# Rescope before dropping extensions: the fixed triggers are carried into the new
	# cluster by pg_upgrade, so both the post-upgrade re-enable and the failure-path
	# re-enable below fire them. Fail-soft: a broken rescope should not block the
	# upgrade — but retry first, since a skipped rescope means the recreation of
	# these extensions silently loses their wiring.
	retry 3 rescope_extension_event_triggers || log "WARNING: failed to rescope extension event triggers"

	# Disable extensions if they're enabled
	# Generate SQL script to re-enable them after upgrade
	for EXTENSION in "${EXTENSIONS_TO_DISABLE[@]}"; do
		EXTENSION_ENABLED=$(run_sql -A -t -c "SELECT EXISTS(SELECT 1 FROM pg_extension WHERE extname = '${EXTENSION}');")
		if [ "$EXTENSION_ENABLED" = "t" ]; then
			# Remember the schema the extension lives in, to recreate it there
			EXTENSION_SCHEMA=$(run_sql -A -t -c "SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON e.extnamespace = n.oid WHERE e.extname = '${EXTENSION}';")
			log "Disabling extension ${EXTENSION} (schema: ${EXTENSION_SCHEMA})"
			run_sql -c "DROP EXTENSION IF EXISTS ${EXTENSION} CASCADE;"
			cat <<EOF >>$POST_UPGRADE_EXTENSION_SCRIPT
DO \$\$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = '${EXTENSION}') THEN
        CREATE EXTENSION IF NOT EXISTS ${EXTENSION} WITH SCHEMA ${EXTENSION_SCHEMA} CASCADE;
    END IF;
END;
\$\$;
EOF
		fi
	done
}

# Copies the OrioleDB data (outside the regular relation files, so pg_upgrade
# does not carry it) from the old data directory to the new one.
# Copy, never move or link: the source must stay usable for rollback. Must run
# after pg_upgrade, whose start/stop of the old cluster rewrites these dirs.
function copy_orioledb_data {
	local dir

	log "12.1. Copying OrioleDB data to the new cluster"

	if [ ! -d "$PGDATAOLD/orioledb_data" ]; then
		log "ERROR: $PGDATAOLD/orioledb_data does not exist; cannot carry over OrioleDB data."
		false # not exit: let the ERR trap run cleanup
	fi

	# pg_upgrade's start of the new cluster created its own (empty) OrioleDB
	# state; cp would merge into it, so replace it as pg_upgrade does for pg_xact
	rm -rf "$PGDATANEW/orioledb_data" "$PGDATANEW/orioledb_undo"

	for dir in orioledb_data orioledb_undo; do
		cp -a "$PGDATAOLD/$dir" "$PGDATANEW/"
	done
	sync
}

function initiate_upgrade {
	# This runs in a background subshell, where the parent's traps do not apply.
	trap on_exit EXIT
	trap 'exit 143' TERM
	trap 'exit 130' INT

	# Before anything destructive: no || true here, a timer firing mid-upgrade is
	# exactly what this guards against, and failing now leaves the project untouched.
	# Interrupting an apt-daily run can leave dpkg half-configured; step 2's
	# `dpkg --configure -a` repairs that a moment later.
	if [ -z "$IS_CI" ] && [ -z "$IS_LOCAL_UPGRADE" ]; then
		log "0. Masking conflicting systemd timers"
		retry 3 disable_conflicting_timers
	fi

	# 2 GiB: enough headroom for the Nix store realize onto / (see check_free_space)
	check_free_space $((2 * 1024 * 1024))

	mkdir -p "$MOUNT_POINT"
	SHARED_PRELOAD_LIBRARIES=$(grep '^[[:space:]]*shared_preload_libraries' "$POSTGRES_CONFIG_PATH" | sed "s/shared_preload_libraries =\s\{0,1\}'\(.*\)'.*/\1/")

	# Wrappers officially launched in PG15; PG14 version is incompatible
	if [[ $OLD_PGVERSION =~ 14* ]]; then
		SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/wrappers//" | xargs)
	fi

	# Timescale is no longer supported for PG17+ upgrades
	if [[ $PGVERSION != "15" ]]; then
		SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/timescaledb//" | xargs)
	fi

	SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/pg_cron//" | xargs)
	SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/pg_net//" | xargs)
	SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/check_role_membership//" | xargs)
	SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/safeupdate//" | xargs)
	SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/pg_backtrace//" | xargs)

	# Exclude empty-string entries, as well as leading/trailing commas and spaces resulting from the above lib exclusions
	#  i.e. " , pg_stat_statements, , pgsodium, " -> "pg_stat_statements, pgsodium"
	SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | tr ',' ' ' | tr -s ' ' | tr ' ' ', ')

	# Account for trailing comma
	# eg. "...,auto_explain,pg_tle,plan_filter," -> "...,auto_explain,pg_tle,plan_filter"
	if [[ ${SHARED_PRELOAD_LIBRARIES: -1} == "," ]]; then
		# clean up trailing comma
		SHARED_PRELOAD_LIBRARIES=$(echo "$SHARED_PRELOAD_LIBRARIES" | sed "s/.$//" | xargs)
	fi

	PGDATAOLD=$(grep '^[[:space:]]*data_directory' "$POSTGRES_CONFIG_PATH" | sed "s/data_directory = '\(.*\)'.*/\1/")

	# OrioleDB source: orioledb is preloaded (whole entry, not a substring)
	PG_FLAVOR="vanilla"
	if [[ ",${SHARED_PRELOAD_LIBRARIES// /}," == *,orioledb,* ]]; then
		PG_FLAVOR="orioledb"
	fi
	log "Source engine: $PG_FLAVOR"

	if [ "$PG_FLAVOR" = "orioledb" ]; then
		TABLESPACE_COUNT=$(run_sql -A -t -c "SELECT count(*) FROM pg_tablespace WHERE spcname NOT IN ('pg_default', 'pg_global');")
		if [ "$TABLESPACE_COUNT" != "0" ]; then
			log "ERROR: user tablespaces are not supported for OrioleDB upgrades: their OrioleDB data lives outside the data directory and would not be carried over."
			false # not exit: let the ERR trap run cleanup
		fi
	fi

	# Check if old cluster has data checksums enabled
	CHECKSUM_VERSION=$("$PGBINOLD/pg_controldata" "$PGDATAOLD" | grep -i checksum | awk '{print $NF}')
	if [ "$CHECKSUM_VERSION" != "0" ]; then
		CHECKSUM_FLAG="--data-checksums"
	else
		CHECKSUM_FLAG=""
	fi

	PGDATANEW="$MOUNT_POINT/pgdata"

	# running upgrade using at least 1 cpu core
	WORKERS=$(nproc | awk '{ print ($1 == 1 ? 1 : $1 - 1) }')

	# To make nix-based upgrades work for testing, create a pg binaries tarball with the following contents:
	#  - nix_flake_version - a7189a68ed4ea78c1e73991b5f271043636cf074
	# Where the value is the commit hash of the nix flake that contains the binaries

	if [ -n "$IS_LOCAL_UPGRADE" ]; then
		mkdir -p "$PG_UPGRADE_BIN_DIR"
		mkdir -p /tmp/persistent/
		if [ -n "$NIX_FLAKE_VERSION" ]; then
			echo "$NIX_FLAKE_VERSION" >"$PG_UPGRADE_BIN_DIR/nix_flake_version"
		else
			echo "a7189a68ed4ea78c1e73991b5f271043636cf074" >"$PG_UPGRADE_BIN_DIR/nix_flake_version"
		fi

		tar -czf "/tmp/persistent/pg_upgrade_bin.tar.gz" -C "/tmp/pg_upgrade_bin" .
		rm -rf /tmp/pg_upgrade_bin/
	fi

	log "1. Extracting pg_upgrade binaries"
	mkdir -p "/tmp/pg_upgrade_bin"
	tar zxf "/tmp/persistent/pg_upgrade_bin.tar.gz" -C "/tmp/pg_upgrade_bin"

	PGSHARENEW="$PG_UPGRADE_BIN_DIR/share"

	if [ -f "$PG_UPGRADE_BIN_DIR/nix_flake_version" ]; then
		IS_NIX_UPGRADE="true"
		NIX_FLAKE_VERSION=$(cat "$PG_UPGRADE_BIN_DIR/nix_flake_version")

		if [ "$IS_NIX_BASED_SYSTEM" = "false" ]; then
			if [ ! -f /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh ]; then
				if ! command -v nix >/dev/null; then
					log "1.1. Nix is not installed; installing."

					if [ -f "$NIX_INSTALLER_PACKAGE_PATH" ]; then
						log "1.1.1. Installing Nix using the provided installer"
						tar -xzf "$NIX_INSTALLER_PACKAGE_PATH" -C /tmp/persistent/
						chmod +x "$NIX_INSTALLER_PATH"
						"$NIX_INSTALLER_PATH" install --no-confirm \
							--extra-conf "substituters = https://cache.nixos.org https://nix-postgres-artifacts.s3.dualstack.us-east-1.amazonaws.com" \
							--extra-conf "trusted-public-keys = nix-postgres-artifacts:dGZlQOvKcNEjvT7QEAJbcV6b6uk7VF/hWMjhYleiaLI= cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
					else
						log "1.1.1. Installing Nix using the official installer"
						NIX_OFFICIAL_INSTALLER=$(mktemp)
						curl -fsSL "https://releases.nixos.org/nix/nix-${NIX_VERSION}/install" -o "$NIX_OFFICIAL_INSTALLER"
						echo "${NIX_OFFICIAL_INSTALLER_SHA256}  ${NIX_OFFICIAL_INSTALLER}" | sha256sum -c -
						sh "$NIX_OFFICIAL_INSTALLER" --yes --daemon --nix-extra-conf-file /dev/stdin <<EXTRA_NIX_CONF
extra-experimental-features = nix-command flakes
extra-substituters = https://nix-postgres-artifacts.s3.dualstack.us-east-1.amazonaws.com
extra-trusted-public-keys = nix-postgres-artifacts:dGZlQOvKcNEjvT7QEAJbcV6b6uk7VF/hWMjhYleiaLI=
EXTRA_NIX_CONF
						rm -f "$NIX_OFFICIAL_INSTALLER"
					fi
				else
					log "1.1. Nix is installed; moving on."
				fi
			fi
		fi

		log "1.2. Fetching store path for flake revision: $NIX_FLAKE_VERSION"
		# shellcheck disable=SC1091
		source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
		nix --version
		nix-collect-garbage -d >/tmp/pg_upgrade-nix-gc.log 2>&1 || true

		# Determine system architecture
		ARCH=$(uname -m)
		if [ "$ARCH" = "aarch64" ]; then
			SYSTEM="aarch64-linux"
		elif [ "$ARCH" = "x86_64" ]; then
			SYSTEM="x86_64-linux"
		else
			log "ERROR: Unsupported architecture: $ARCH"
			# fail as a command, not exit 1: exit skips the ERR trap, so cleanup
			# would never restore the masked timers or write the status file
			false
		fi

		# Fetch store path from catalog (avoids expensive nix eval - prevents OOM on small instances)
		# Each postgres version has its own catalog file: {git_sha}-{package}-{system}.json
		# where package is psql_{version}, or psql_orioledb-{version} for OrioleDB sources
		CATALOG_PACKAGE="psql_${PGVERSION}"
		if [ "$PG_FLAVOR" = "orioledb" ]; then
			CATALOG_PACKAGE="psql_orioledb-${PGVERSION}"
		fi
		log "Catalog package: $CATALOG_PACKAGE"
		CATALOG_S3="s3://supabase-internal-artifacts/nix-catalog/${NIX_FLAKE_VERSION}-${CATALOG_PACKAGE}-${SYSTEM}.json"
		CATALOG_LOCAL="/tmp/nix-catalog-${NIX_FLAKE_VERSION}-${CATALOG_PACKAGE}-${SYSTEM}.json"
		log "Fetching catalog from: $CATALOG_S3"

		if ! aws s3 cp "$CATALOG_S3" "$CATALOG_LOCAL" --region ap-southeast-1; then
			log "ERROR: Failed to fetch catalog from $CATALOG_S3"
			false # not exit: let the ERR trap run cleanup
		fi

		STORE_PATH=$(jq -r ".\"${SYSTEM}\"" "$CATALOG_LOCAL")

		if [ -z "$STORE_PATH" ] || [ "$STORE_PATH" = "null" ]; then
			log "ERROR: Could not find store path in catalog for ${SYSTEM}"
			log "Catalog contents:"
			jq . "$CATALOG_LOCAL"
			false # not exit: let the ERR trap run cleanup
		fi

		log "Store path: $STORE_PATH"

		# Realize the closure from the binary cache and root it in the pg-upgrade
		# profile, so a GC can't remove it mid-upgrade.
		#
		# Re-check free space here: the earlier check at the top of initiate_upgrade
		# only guarantees headroom at entry, and the tarball extraction / nix install
		# / catalog download above can already have eaten into that reserve before
		# the realize (the actual big consumer) starts.
		check_free_space $((2 * 1024 * 1024))

		nix_store_ok="false"
		for attempt in 1 2 3; do
			if nix-env --option stalled-download-timeout 60 --profile /nix/var/nix/profiles/pg-upgrade --set "$STORE_PATH"; then
				nix_store_ok="true"
				break
			fi
			if [ "$attempt" -lt 3 ]; then
				log "WARNING: nix-env --set attempt ${attempt}/3 for $STORE_PATH failed; retrying"
			else
				log "ERROR: nix-env --set failed after 3 attempts for $STORE_PATH"
			fi
		done
		[ "$nix_store_ok" = "true" ]

		# Closure is realized, so the multi-GB Nix reserve is no longer needed; just
		# confirm enough room remains for the lighter apt/locale-gen work still ahead.
		check_free_space $((512 * 1024))

		PG_UPGRADE_BIN_DIR="$STORE_PATH"
		PGSHARENEW="$PG_UPGRADE_BIN_DIR/share/postgresql"
	fi

	PGBINNEW="$PG_UPGRADE_BIN_DIR/bin"
	PGLIBNEW="$PG_UPGRADE_BIN_DIR/lib"

	# Still before the source is stopped (step 9): failing here is harmless.
	if [ "$PG_FLAVOR" = "orioledb" ] && [ ! -e "$PGLIBNEW/orioledb.so" ] && [ ! -e "$PGSHARENEW/extension/orioledb.control" ]; then
		log "ERROR: the new binaries do not contain OrioleDB (no orioledb.so or orioledb.control in $PG_UPGRADE_BIN_DIR); cannot upgrade an OrioleDB source."
		false # not exit: let the ERR trap run cleanup
	fi

	# copy upgrade-specific pgsodium_getkey script into the share dir
	chmod +x "$SCRIPT_DIR/pgsodium_getkey.sh"
	mkdir -p "$PGSHARENEW/extension"
	cp "$SCRIPT_DIR/pgsodium_getkey.sh" "$PGSHARENEW/extension/pgsodium_getkey"
	if [ -d "/var/lib/postgresql/extension/" ]; then
		cp "$SCRIPT_DIR/pgsodium_getkey.sh" "/var/lib/postgresql/extension/pgsodium_getkey"
		chown postgres:postgres "/var/lib/postgresql/extension/pgsodium_getkey"
	fi

	chown -R postgres:postgres "/tmp/pg_upgrade_bin/$PGVERSION"

	# upgrade job outputs a log in the cwd; needs write permissions
	mkdir -p /tmp/pg_upgrade/
	chown -R postgres:postgres /tmp/pg_upgrade/
	cd /tmp/pg_upgrade/

	# Fixing erros generated by previous dpkg executions (package upgrades et co)
	log "2. Fixing potential errors generated by dpkg"
	log "2.1 Killing off any old hanging apt-get processes"
	# One hour is old enough to be bad
	pkill -f apt-get --older 3600 2>/dev/null || log "No hanging apt-get processes found"
	DEBIAN_FRONTEND=noninteractive dpkg --configure -a --force-confold || true # handle errors generated by dpkg

	log "4. Setup locale if required"
	if ! grep -q "^en_US.UTF-8" /etc/locale.gen; then
		echo "en_US.UTF-8 UTF-8" >>/etc/locale.gen
	fi
	if ! grep -q "^C.UTF-8" /etc/locale.gen; then
		echo "C.UTF-8 UTF-8" >>/etc/locale.gen
	fi
	locale-gen

	if [ -z "$IS_CI" ] && [ -z "$IS_LOCAL_UPGRADE" ]; then
		# DATABASE_UPGRADE_DATA_MIGRATION_DEVICE_NAME = '/dev/xvdp' can be derived from the worker mount
		log "5. Determining block device to mount"
		# lsb release
		UBUNTU_VERSION=$(lsb_release -rs)
		# install amazon disk utilities if not present on 24.04
		if [ "${UBUNTU_VERSION}" = "24.04" ] && ! /usr/bin/dpkg-query -W amazon-ec2-utils >/dev/null 2>&1; then
			apt-get -o DPkg::Lock::Timeout=600 update
			apt-get -o DPkg::Lock::Timeout=600 install -y amazon-ec2-utils || true
		fi
		if command -v ebsnvme-id >/dev/null 2>&1 && /usr/bin/dpkg-query -W amazon-ec2-utils >/dev/null 2>&1; then
			for nvme_dev in $(lsblk -dprno name,size,mountpoint,type | grep disk | awk '{print $1}'); do
				if [ -b "$nvme_dev" ]; then
					mapping=$(ebsnvme-id -b "$nvme_dev" 2>/dev/null)
					if [[ $mapping == "xvdp" || $mapping == "/dev/xvdp" ]]; then
						BLOCK_DEVICE="$nvme_dev"
						break
					fi
				fi
			done
		fi

		# Fallback to lsblk if ebsnvme-id is not available or no mapping found, pre ubuntu 20.04
		if [ -z "${BLOCK_DEVICE:-}" ]; then
			log "No block device found using ebsnvme-id, falling back to lsblk"
			# awk NF==3 prints lines with exactly 3 fields, which are the block devices currently not mounted anywhere
			# excluding nvme0 since it is the root disk
			BLOCK_DEVICE=$(lsblk -dprno name,size,mountpoint,type | grep "disk" | grep -v "nvme0" | awk 'NF==3 { print $1; exit }') # exit ensures we grab the first only
		fi

		log "Block device found: $BLOCK_DEVICE"

		mkdir -p "$MOUNT_POINT"
		log "6. Mounting block device"

		sleep 5
		e2fsck -pf "$BLOCK_DEVICE"

		sleep 1
		mount "$BLOCK_DEVICE" "$MOUNT_POINT"

		sleep 1
		resize2fs "$BLOCK_DEVICE"
	else
		mkdir -p "$MOUNT_POINT"
	fi

	# in prepare.sh script we copy 2 files in the /data of the TARGET
	# to somehow 'ship them' here on the SOURCE
	# pgsodium_root.key to be used with the pgsodium extension
	# upgrade-reporting-credentials is the ANON jwt key used to ship_logs

	# get the pgsodium_root.key from the TARGET
	# and copy it on the SOURCE (local)

	if [ -f "$MOUNT_POINT/pgsodium_root.key" ]; then
		cp "$MOUNT_POINT/pgsodium_root.key" /etc/postgresql-custom/pgsodium_root.key
		chown postgres:postgres /etc/postgresql-custom/pgsodium_root.key
		chmod 640 /etc/postgresql-custom/pgsodium_root.key
	fi

	# get the upgrade-reporting-credentials.target from the TARGET
	# and install it on the SOURCE (local): replace the existing key if any,
	# otherwise simply create it.

	if [ -f "$MOUNT_POINT/upgrade-reporting-credentials.target" ]; then
		# the fresh ANON key will replace a potentially old and unvalid one
		# preventing the logs to be shipped (curl post would then fail).
		# Optional feature: never fail the upgrade because of it.
		# keep a backup of the previous key, if there was one
		had_previous_key=false
		if [ -f /root/upgrade-reporting-credentials ]; then
			had_previous_key=true
			cp -p /root/upgrade-reporting-credentials /root/upgrade-reporting-credentials.bkp || true
		fi
		if mv -f "$MOUNT_POINT/upgrade-reporting-credentials.target" /root/upgrade-reporting-credentials; then
			chown root:root /root/upgrade-reporting-credentials || true
			chmod 600 /root/upgrade-reporting-credentials || true
			# shellcheck disable=SC2034
			REPORTING_ANON_KEY=$(cat /root/upgrade-reporting-credentials) || true
		else
			log "WARNING: could not install the new reporting credentials; keeping the previous ones (if any)"
			# restore the old key if it has been lost
			if [ "$had_previous_key" = true ] && [ ! -f /root/upgrade-reporting-credentials ] && [ -f /root/upgrade-reporting-credentials.bkp ]; then
				mv /root/upgrade-reporting-credentials.bkp /root/upgrade-reporting-credentials || true
			fi
		fi
	fi

	log "7. Disabling extensions and generating post-upgrade script"
	handle_extensions

	log "8.1. Granting SUPERUSER to postgres user"
	run_sql -c "ALTER USER postgres WITH SUPERUSER;"

	if [ "$OLD_BOOTSTRAP_USER" = "postgres" ]; then
		log "8.2. Swap postgres & supabase_admin roles as we're upgrading a project with postgres as bootstrap user"
		swap_postgres_and_supabase_admin
	fi

	if [ -z "$IS_NIX_UPGRADE" ]; then
		if [ -d "/usr/share/postgresql/${PGVERSION}" ]; then
			mv "/usr/share/postgresql/${PGVERSION}" "/usr/share/postgresql/${PGVERSION}.bak"
		fi

		ln -s "$PGSHARENEW" "/usr/share/postgresql/${PGVERSION}"
		cp --remove-destination "$PGLIBNEW"/*.control "$PGSHARENEW/extension/"
		cp --remove-destination "$PGLIBNEW"/*.sql "$PGSHARENEW/extension/"

		export LD_LIBRARY_PATH="${PGLIBNEW}"
	fi

	# This line avoids the need to supply the supabase_admin password on the old
	# instance, since pg_upgrade connects to the db as supabase_admin using unix
	# sockets, which is gated behind scram-sha-256 per pg_hba.conf.j2. The new
	# instance is unaffected.
	if ! grep -q "local all supabase_admin trust" /etc/postgresql/pg_hba.conf; then
		echo "local all supabase_admin trust
$(cat /etc/postgresql/pg_hba.conf)" >/etc/postgresql/pg_hba.conf
		run_sql -c "select pg_reload_conf();"
	fi

	TMP_CONFIG="/tmp/pg_upgrade/postgresql.conf"
	cp "$POSTGRES_CONFIG_PATH" "$TMP_CONFIG"

	# Check if max_slot_wal_keep_size exists in the config
	# Add the setting if not found
	echo "max_slot_wal_keep_size = -1" >>"$TMP_CONFIG"

	# Remove db_user_namespace if upgrading from PG15 or lower to PG16+
	if [[ ${OLD_PGVERSION%%.*} -le 15 && ${PGVERSION%%.*} -ge 16 ]]; then
		sed -i '/^db_user_namespace/d' "$TMP_CONFIG"
	fi

	# The site profile link (/nix/var/nix/profiles/site/lib/postgresql) holds extensions (supautils) built for the old major version, which the new cluster can't load.
	# Without this config both clusters load the copies bundled with their own postgres package from $libdir.
	sed -i '/^dynamic_library_path/d' "$TMP_CONFIG"

	chown postgres:postgres "$TMP_CONFIG"

	UPGRADE_COMMAND=$(
		cat <<EOF
    time ${PGBINNEW}/pg_upgrade \
    --old-bindir="${PGBINOLD}" \
    --new-bindir=${PGBINNEW} \
    --old-datadir=${PGDATAOLD} \
    --new-datadir=${PGDATANEW} \
    --username=supabase_admin \
    --jobs="${WORKERS}" -r \
    --old-options="-c config_file=$TMP_CONFIG" \
    --old-options="-c shared_preload_libraries='${SHARED_PRELOAD_LIBRARIES}'" \
    --new-options="-c data_directory=${PGDATANEW}" \
    --new-options="-c config_file=$TMP_CONFIG" \
    --new-options="-c shared_preload_libraries='${SHARED_PRELOAD_LIBRARIES}'"
EOF
	)

	if [ "$IS_NIX_BASED_SYSTEM" = "true" ]; then
		UPGRADE_COMMAND=". /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh && $UPGRADE_COMMAND"
	fi

	log "9. Stopping SOURCE postgres and ensuring it says stopped"
	# Extra work to ensure postgres is actually stopped
	#  Mostly needed for PG12 projects with odd systemd unit behavior
	if [ -z "$IS_CI" ]; then
		retry 5 systemctl restart postgresql
		systemctl disable postgresql
		retry 5 systemctl stop postgresql

		sleep 3
		systemctl stop postgresql

		block_postgres_start
	else
		CI_stop_postgres
	fi

	#CHECKSUM_FLAG="--data-checksums" if the SOURCE cluster has checksums
	#CHECKSUM_FLAG=""                 if the SOURCE doesn't have them (yet)
	#                                 in this case the following code adds them

	if [[ $CHECKSUM_FLAG == "" ]]; then

		# old db hasn't got checksum, we will enable it its overall size
		# (${PGDATAOLD}) is <= 20 Gb

		# 20 gb = 20 x 1024 x 1024 = 20971520
		MAX_SIZE=$((20 * 1024 * 1024))

		PGDATAOLD_SIZE=$(du -skL "${PGDATAOLD}" | cut -f1)

		if [[ $PGDATAOLD_SIZE -le $MAX_SIZE ]]; then

			log "9.1. adding checksums to SOURCE PG (<20 Gb)"

			# pg_checksums -e does not verify existing pages. A run over
			# MAX_DURATION won't fail the upgrade, and let the database without
			# checksums enabled

			MAX_DURATION="10m"
			KILL_AFTER="15s"
			STATUS=0
			timeout -k "${KILL_AFTER}" "${MAX_DURATION}" "${PGBINOLD}"/pg_checksums -e "${PGDATAOLD}" || STATUS=$?

			case $STATUS in
			0)
				log "adding checksums SUCCEEDED."
				CHECKSUM_FLAG="--data-checksums"
				;;
			124 | 137)
				log "adding checksums FAILED. Max time (${MAX_DURATION}) reached!"
				CHECKSUM_FLAG=""
				;;
			*)
				log "adding checksums FAILED with error code ${STATUS}!"
				CHECKSUM_FLAG=""
				;;
			esac

		else

			log "9.1. did *not* add checksums to SOURCE PG: size $PGDATAOLD_SIZE > 20 Gb!"

		fi

	else

		log "9.1. checksums already present on SOURCE"

	fi

	log "10. Creating new data directory, initializing database"
	chown -R postgres:postgres "$MOUNT_POINT/"
	rm -rf "${PGDATANEW:?}/"

	if [ "$IS_NIX_UPGRADE" = "true" ]; then
		if [[ ${PGVERSION%%.*} -ge 16 ]]; then
			LC_ALL=en_US.UTF-8 LC_CTYPE=en_US.UTF-8 LC_COLLATE=en_US.UTF-8 LANGUAGE=en_US.UTF-8 LANG=en_US.UTF-8 LOCALE_ARCHIVE=/usr/lib/locale/locale-archive su -c ". /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh && $PGBINNEW/initdb --allow-group-access $CHECKSUM_FLAG --encoding=$SERVER_ENCODING --locale-provider=icu --icu-locale=en_US.UTF-8 -L $PGSHARENEW -D $PGDATANEW/ --username=supabase_admin" -s "$SHELL" postgres
		else
			LC_ALL=en_US.UTF-8 LC_CTYPE=$SERVER_LC_CTYPE LC_COLLATE=$SERVER_LC_COLLATE LANGUAGE=en_US.UTF-8 LANG=en_US.UTF-8 LOCALE_ARCHIVE=/usr/lib/locale/locale-archive su -c ". /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh && $PGBINNEW/initdb --allow-group-access $CHECKSUM_FLAG --encoding=$SERVER_ENCODING --lc-collate=$SERVER_LC_COLLATE --lc-ctype=$SERVER_LC_CTYPE -L $PGSHARENEW -D $PGDATANEW/ --username=supabase_admin" -s "$SHELL" postgres
		fi
	else
		su -c "$PGBINNEW/initdb --allow-group-access $CHECKSUM_FLAG -L $PGSHARENEW -D $PGDATANEW/ --username=supabase_admin" -s "$SHELL" postgres
	fi

	log "11. pg_upgrade --check(ing) compatibility of old/new clusters"
	if [[ ${PGVERSION%%.*} -ge 16 ]]; then
		GRN_PLUGINS_DIR=/var/lib/postgresql/.nix-profile/lib/groonga/plugins LC_ALL=en_US.UTF-8 LANGUAGE=en_US.UTF-8 LANG=en_US.UTF-8 LOCALE_ARCHIVE=/usr/lib/locale/locale-archive su -pc "$UPGRADE_COMMAND --check" -s "$SHELL" postgres
	else
		GRN_PLUGINS_DIR=/var/lib/postgresql/.nix-profile/lib/groonga/plugins LC_ALL=en_US.UTF-8 LC_CTYPE=$SERVER_LC_CTYPE LC_COLLATE=$SERVER_LC_COLLATE LANGUAGE=en_US.UTF-8 LANG=en_US.UTF-8 LOCALE_ARCHIVE=/usr/lib/locale/locale-archive su -pc "$UPGRADE_COMMAND --check" -s "$SHELL" postgres
	fi

	start_pid_lock_watcher

	# Start the pg_upgrade from PGDATAOLD to PGDATANEW..
	log "12. pg_upgrade PGDATAOLD to PGDATANEW"
	if [[ ${PGVERSION%%.*} -ge 16 ]]; then
		GRN_PLUGINS_DIR=/var/lib/postgresql/.nix-profile/lib/groonga/plugins LC_ALL=en_US.UTF-8 LANGUAGE=en_US.UTF-8 LANG=en_US.UTF-8 LOCALE_ARCHIVE=/usr/lib/locale/locale-archive su -pc "$UPGRADE_COMMAND" -s "$SHELL" postgres
	else
		GRN_PLUGINS_DIR=/var/lib/postgresql/.nix-profile/lib/groonga/plugins LC_ALL=en_US.UTF-8 LC_CTYPE=$SERVER_LC_CTYPE LC_COLLATE=$SERVER_LC_COLLATE LANGUAGE=en_US.UTF-8 LANG=en_US.UTF-8 LOCALE_ARCHIVE=/usr/lib/locale/locale-archive su -pc "$UPGRADE_COMMAND" -s "$SHELL" postgres
	fi

	if [ "$PG_FLAVOR" = "orioledb" ]; then
		copy_orioledb_data
	fi

	# The source must have stayed down while both pg_upgrade and
	# copy_orioledb_data read its files.
	if ! assert_source_stayed_down; then
		false # not exit: let the ERR trap run cleanup
	fi

	# copying custom configurations
	log "13. Copying custom configurations"
	mkdir -p "$MOUNT_POINT/conf"
	cp -R /etc/postgresql-custom/* "$MOUNT_POINT/conf/"
	# removing supautils config as to allow the latest one provided by the latest image to be used
	rm -f "$MOUNT_POINT/conf/supautils.conf" || true
	rm -rf "$MOUNT_POINT/conf/extension-custom-scripts" || true

	# removing wal-g config as to allow it to be explicitly enabled on the new instance
	rm -f "$MOUNT_POINT/conf/wal-g.conf"

	# copy sql files generated by pg_upgrade
	log "14. Copying sql files generated by pg_upgrade"
	mkdir -p "$MOUNT_POINT/sql"
	cp /tmp/pg_upgrade/*.sql "$MOUNT_POINT/sql/" || true
	chown -R postgres:postgres "$MOUNT_POINT/sql/"

	log "15. Cleaning up"
	cleanup "complete"
}

trap cleanup ERR

echo "running" >/tmp/pg-upgrade-status
if [ -z "$IS_CI" ] && [ -z "$IS_LOCAL_UPGRADE" ]; then
	log "initiate.sh started"
	initiate_upgrade &
else
	rm -f /tmp/pg-upgrade-status
	initiate_upgrade
fi
