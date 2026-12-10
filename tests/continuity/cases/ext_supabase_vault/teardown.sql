-- ext_supabase_vault teardown: remove the secrets this case and its exercise made.
-- vault has no delete function; the supported cleanup is a plain DELETE on
-- vault.secrets, which postgres is granted (checked on the published 15.20 and
-- 17.12 images: has_table_privilege(..., 'delete') is true and the delete works;
-- postgres has no direct INSERT/UPDATE, so creating/changing goes through
-- vault.create_secret/update_secret). Safe to run twice and when the extension
-- is absent.
-- Never drops the extension.
do $$
begin
  if to_regclass('vault.secrets') is not null then
    delete from vault.secrets
     where name like 'ts\_ext\_supabase\_vault\_%' or name like 'tsx\_ext\_supabase\_vault\_%';
  end if;
end $$;
