-- ext_supabase_vault setup: the extension only (its schema, vault, is fixed). No rows.
-- Never pins a version; the driver chooses it.
create extension if not exists supabase_vault cascade;
