-- ext_supabase_vault verify: read-only; every secret populate created must
-- decrypt through vault.decrypted_secrets to its literal payload, be stored as
-- ciphertext, and postgres must still hold the privileges it needs.
begin transaction read only;

do $$
begin
  assert (select count(*) from vault.secrets where name like 'ts\_ext\_supabase\_vault\_%') = 3,
         format('expected 3 case secrets, found %s', (select count(*) from vault.secrets where name like 'ts\_ext\_supabase\_vault\_%'));

  -- decrypt through the view: literal payloads and descriptions
  assert (select decrypted_secret from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_plain')
         = 'correct horse battery staple', 'plain payload decrypts';
  assert (select description from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_plain')
         = 'plain ascii secret', 'plain description';
  assert (select decrypted_secret from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_unicode')
         = 'pässwörd 🔑 日本語 ✓',
         format('unicode payload decrypts; got %L', (select decrypted_secret from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_unicode'));
  assert (select description from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_unicode')
         = 'unicode secret ✓', 'unicode description';
  assert (select decrypted_secret from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_long')
         = repeat('0123456789abcdef', 512),
         format('long payload decrypts; got length %s', (select length(decrypted_secret) from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_long'));
  assert (select description from vault.decrypted_secrets where name = 'ts_ext_supabase_vault_long')
         = 'long secret, 8192 chars', 'long description';

  -- at rest the payload is ciphertext, not plaintext
  assert (select secret from vault.secrets where name = 'ts_ext_supabase_vault_plain')
         <> 'correct horse battery staple', 'plain payload is encrypted at rest';
  assert (select secret from vault.secrets where name = 'ts_ext_supabase_vault_unicode')
         <> 'pässwörd 🔑 日本語 ✓', 'unicode payload is encrypted at rest';
  assert (select count(*) from vault.secrets
          where name like 'ts\_ext\_supabase\_vault\_%' and secret is not null and length(secret) > 0) = 3,
         'all three have stored ciphertext';
  assert (select count(*) from vault.decrypted_secrets
          where name like 'ts\_ext\_supabase\_vault\_%' and decrypted_secret is distinct from secret) = 3,
         'view decrypts every case secret (decrypted differs from stored)';

  -- grants (these were lost on ALTER EXTENSION UPDATE once)
  assert has_table_privilege('postgres', 'vault.decrypted_secrets', 'select'), 'postgres can select vault.decrypted_secrets';
  assert has_table_privilege('postgres', 'vault.secrets', 'select'), 'postgres can select vault.secrets';
  assert has_table_privilege('postgres', 'vault.secrets', 'delete'), 'postgres can delete from vault.secrets (supported cleanup)';
  assert has_function_privilege('postgres', 'vault.create_secret(text,text,text,uuid)', 'execute'), 'postgres can execute vault.create_secret';
  assert has_function_privilege('postgres', 'vault.update_secret(uuid,text,text,text,uuid)', 'execute'), 'postgres can execute vault.update_secret';

  -- postgres's DIRECT grants. postgres is also a member of service_role and
  -- others, which would mask the loss of these in the has_*_privilege checks.
  assert (select array_agg(a.privilege_type order by a.privilege_type)
            from pg_namespace n, aclexplode(n.nspacl) a
           where n.nspname = 'vault' and a.grantee = 'postgres'::regrole and a.is_grantable) = '{USAGE}',
         'postgres should hold a direct, grantable USAGE on schema vault';
  assert (select array_agg(a.privilege_type order by a.privilege_type)
            from pg_class c, aclexplode(c.relacl) a
           where c.oid = 'vault.secrets'::regclass and a.grantee = 'postgres'::regrole and a.is_grantable)
         = '{DELETE,REFERENCES,SELECT,TRUNCATE}',
         format('postgres should hold direct, grantable DELETE/REFERENCES/SELECT/TRUNCATE on vault.secrets; got %s',
                (select array_agg(a.privilege_type order by a.privilege_type || a.is_grantable::text)
                   from pg_class c, aclexplode(c.relacl) a
                  where c.oid = 'vault.secrets'::regclass and a.grantee = 'postgres'::regrole));
  assert exists (select 1 from pg_class c, aclexplode(c.relacl) a
                  where c.oid = 'vault.decrypted_secrets'::regclass and a.grantee = 'postgres'::regrole
                    and a.privilege_type = 'SELECT' and a.is_grantable),
         'postgres should hold a direct, grantable SELECT on vault.decrypted_secrets';
  assert exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                  where p.oid = 'vault.create_secret(text,text,text,uuid)'::regprocedure and a.grantee = 'postgres'::regrole
                    and a.privilege_type = 'EXECUTE' and a.is_grantable),
         'postgres should hold a direct, grantable EXECUTE on vault.create_secret';
  assert exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                  where p.oid = 'vault.update_secret(uuid,text,text,text,uuid)'::regprocedure and a.grantee = 'postgres'::regrole
                    and a.privilege_type = 'EXECUTE' and a.is_grantable),
         'postgres should hold a direct, grantable EXECUTE on vault.update_secret';
end $$;

commit;
