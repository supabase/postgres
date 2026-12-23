-- migrate:up
alter role supabase_read_only_user set search_path = public, extensions;

-- migrate:down
