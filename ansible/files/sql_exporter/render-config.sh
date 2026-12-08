#!/usr/bin/env bash
# Writes /opt/sql_exporter/sql_exporter.yml with the collectors that match this
# AMI's Postgres release. Run by sql_exporter.service on start
# and reload.
set -euo pipefail

dir=/opt/sql_exporter
# /etc/supabase-release holds the AMI version, e.g. 17.6.1.050 or 17.11.0.001-orioledb.
# An instance only runs the Postgres major its AMI ships, so this is safe before /data is mounted.
release=$(cat /etc/supabase-release)
collectors=sb_global_queries_common
if [ "${release%%.*}" -ge 17 ]; then
	collectors+=", sb_global_queries_pg17plus"
else
	collectors+=", sb_global_queries_pre17"
fi

# orioledb_undo_size() exists from 17.11.0.001-orioledb onwards.
if [[ $release == *-orioledb ]] && [ "$(printf '%s\n' 17.11.0.001 "${release%-orioledb}" | sort -V | head -n1)" = 17.11.0.001 ]; then
	collectors+=", sb_global_queries_orioledb"
fi

cat >"$dir/sql_exporter.yml.tmp" <<YAML
global:
  scrape_timeout_offset: 500ms
  min_interval: 0s
  # One session, like postgres_exporter, so connection_stats counts match.
  max_connections: 1
  max_idle_connections: 1
  max_connection_lifetime: 10m
  scrape_error_drop_interval: 5m
target:
  data_source_name: "postgres://supabase_admin@localhost:5432/postgres?sslmode=disable&application_name=sql_exporter&statement_timeout=20s&lock_timeout=2min&pg_stat_statements.track=none"
  collectors: [$collectors]
collector_files:
  - "$dir/queries/*.yml"
YAML
mv "$dir/sql_exporter.yml.tmp" "$dir/sql_exporter.yml"
