-- ext_pgcrypto touch: new hashes and ciphertexts through the existing table,
-- next to the old ones, then rolled back so verify.sql still passes.
begin;
set local search_path = ts_ext_pgcrypto, extensions, public;
do $$
declare
  h text;
begin
  insert into ts_ext_pgcrypto.creds (id, label, password, pw_hash, mac, sealed)
  values (100, 'bf', 'new password', crypt('new password', gen_salt('bf', 6)),
          hmac('new password', 'ts-key', 'sha256'), pgp_sym_encrypt('new password', 'ts-passphrase'));
  select pw_hash into h from ts_ext_pgcrypto.creds where id = 100;
  assert crypt('new password', h) = h, 'new bcrypt hash verifies';
  assert crypt('old password', h) <> h, 'new bcrypt hash rejects a wrong password';
  assert pgp_sym_decrypt((select sealed from ts_ext_pgcrypto.creds where id = 100), 'ts-passphrase') = 'new password',
    'new ciphertext decrypts';

  -- an old row can be re-hashed with a new salt and still verifies the same password
  update ts_ext_pgcrypto.creds set pw_hash = crypt(password, gen_salt('bf', 6)) where id = 2;
  assert (select crypt(password, pw_hash) = pw_hash from ts_ext_pgcrypto.creds where id = 2)
         and (select pw_hash like '$2a$06$%' from ts_ext_pgcrypto.creds where id = 2),
    'old row re-hashed to bcrypt verifies';
  -- while rows hashed by the old version still verify
  assert (select bool_and(crypt(password, pw_hash) = pw_hash) from ts_ext_pgcrypto.creds where id in (1, 3, 4, 5, 6, 7)),
    'untouched old hashes still verify next to new ones';
  delete from ts_ext_pgcrypto.creds where id = 100;
  assert (select count(*) from ts_ext_pgcrypto.creds) = 7, 'back to 7 rows';
end $$;
rollback;
