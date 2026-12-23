-- migrate:up
alter role postgres set search_path = public, extensions;

-- migrate:down
