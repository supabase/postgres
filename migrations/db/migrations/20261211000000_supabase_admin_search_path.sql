-- migrate:up
alter role supabase_admin set search_path = "$user", public, auth, extensions;

-- migrate:down
