-- ext_supabase_vault touch: write through the populated secrets using the
-- public API plus the supported DELETE on vault.secrets, assert the effects,
-- then roll back so verify.sql still passes.
begin;
do $$
declare
  sid uuid;
  sid2 uuid;
begin
  select s.id into strict sid from vault.secrets s where s.name = 'ts_ext_supabase_vault_plain';

  perform vault.update_secret(sid, 'rotated value ✓');
  assert (select decrypted_secret from vault.decrypted_secrets where vault.decrypted_secrets.id = sid) = 'rotated value ✓',
         'update_secret changed the decrypted value';
  assert (select name from vault.decrypted_secrets where vault.decrypted_secrets.id = sid) = 'ts_ext_supabase_vault_plain',
         'update_secret kept the name';
  assert (select description from vault.decrypted_secrets where vault.decrypted_secrets.id = sid) = 'plain ascii secret',
         'update_secret kept the description';

  perform vault.update_secret(sid, new_description := 'changed description');
  assert (select decrypted_secret from vault.decrypted_secrets where vault.decrypted_secrets.id = sid) = 'rotated value ✓',
         'description-only update kept the value';

  sid2 := vault.create_secret('another one', 'ts_ext_supabase_vault_touch', 'created by touch');
  assert (select decrypted_secret from vault.decrypted_secrets where vault.decrypted_secrets.id = sid2) = 'another one', 'new secret decrypts';
  assert (select count(*) from vault.secrets where name like 'ts\_ext\_supabase\_vault\_%') = 4, 'four case secrets visible';

  -- deleting a secret directly is the supported removal path
  delete from vault.secrets where id = sid2;
  assert not exists (select 1 from vault.decrypted_secrets where vault.decrypted_secrets.id = sid2), 'deleted secret is gone from the view';
  assert (select count(*) from vault.secrets where name like 'ts\_ext\_supabase\_vault\_%') = 3, 'back to three case secrets';

  -- untouched secrets still decrypt
  assert (select decrypted_secret from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_unicode') = 'pässwörd 🔑 日本語 ✓',
         'unicode secret still decrypts';
end $$;
rollback;
