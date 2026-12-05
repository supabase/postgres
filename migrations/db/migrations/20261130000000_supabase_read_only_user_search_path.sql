-- migrate:up
-- Give the read-only role the search_path that postgres has, so that names in the extensions schema
-- (pgvector's <=> operator, for one) resolve the same way on a read-only connection.
alter role supabase_read_only_user set search_path = "$user", public, extensions;

-- migrate:down
