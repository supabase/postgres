-- ext_pg_cron setup: the extension only (its schema, cron, is fixed). No rows.
-- Never pins a version; the driver chooses it (CREATE EXTENSION ... VERSION).
create extension if not exists pg_cron;
