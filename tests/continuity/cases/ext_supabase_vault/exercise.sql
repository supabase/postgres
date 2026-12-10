-- ext_supabase_vault exercise: create, read and update a secret of its own;
-- uses nothing from setup/populate. Rolled back; safe to run concurrently
-- (secret name carries the backend pid).
begin;
do $$
declare
  n text := 'tsx_ext_supabase_vault_' || pg_backend_pid();
  sid uuid;
begin
  sid := vault.create_secret('first value', n, 'exercise secret');
  assert (select decrypted_secret from vault.decrypted_secrets where name = n) = 'first value', 'created secret decrypts';
  assert (select description from vault.decrypted_secrets where name = n) = 'exercise secret', 'description stored';
  assert (select secret from vault.secrets where name = n) <> 'first value', 'stored value is ciphertext';

  perform vault.update_secret(sid, 'second value');
  assert (select decrypted_secret from vault.decrypted_secrets where name = n) = 'second value', 'updated secret decrypts';

  -- encryption is bound to the row: same payload, different secret, different ciphertext
  perform vault.create_secret('second value', n || '_b');
  assert (select count(distinct secret) from vault.secrets where name in (n, n || '_b')) = 2, 'ciphertexts differ per secret';
end $$;
rollback;
