-- ext_pgcrypto verify: read-only; hashes, MACs and ciphertexts stored by
-- populate (possibly by an older pgcrypto) still verify with the current one.
begin transaction read only;
set local search_path = ts_ext_pgcrypto, extensions, public;

do $$
declare
  r record;
begin
  assert (select count(*) from ts_ext_pgcrypto.creds) = 7, 'creds has 7 rows';

  for r in select * from ts_ext_pgcrypto.creds order by id loop
    -- a stored hash verifies the right password, and only that one
    assert crypt(r.password, r.pw_hash) = r.pw_hash,
      format('crypt(password, stored hash) reproduces the hash for id %s (%s)', r.id, r.label);
    assert crypt('x' || r.password, r.pw_hash) <> r.pw_hash,
      format('a wrong password does not match the stored hash for id %s (%s)', r.id, r.label);
    -- hmac stored earlier is reproduced
    assert hmac(r.password, 'ts-key', 'sha256') = r.mac, format('stored hmac reproduced for id %s', r.id);
    assert hmac(r.password, 'other-key', 'sha256') <> r.mac, format('hmac depends on the key for id %s', r.id);
    -- the ciphertext sealed earlier decrypts
    assert pgp_sym_decrypt(r.sealed, 'ts-passphrase') = r.password,
      format('stored pgp_sym ciphertext decrypts to the password for id %s', r.id);
  end loop;

  -- algorithm identified by the hash prefix
  assert (select pw_hash from ts_ext_pgcrypto.creds where id = 1) like '$2a$06$%', 'id 1 is bcrypt cost 6';
  assert (select pw_hash from ts_ext_pgcrypto.creds where id = 2) like '$1$%', 'id 2 is md5-crypt';
  assert (select pw_hash from ts_ext_pgcrypto.creds where id = 3) like '\_%', 'id 3 is extended DES';
  assert length((select pw_hash from ts_ext_pgcrypto.creds where id = 4)) = 13, 'id 4 is traditional DES';

  -- fixed-salt hashes are deterministic: literal values
  assert (select pw_hash from ts_ext_pgcrypto.creds where id = 5) = '$2a$06$abcdefghijklmnopqrstuuNBpXtlux7FnXJE0fnrtkSXNhdOGmWHu',
    'stored bcrypt with fixed salt, got ' || (select pw_hash from ts_ext_pgcrypto.creds where id = 5);
  assert (select pw_hash from ts_ext_pgcrypto.creds where id = 6) = '$1$abcdefgh$G//4keteveJp0qb8z2DxG/',
    'stored md5-crypt with fixed salt, got ' || (select pw_hash from ts_ext_pgcrypto.creds where id = 6);
  assert (select pw_hash from ts_ext_pgcrypto.creds where id = 7) = 'abJnggxhB/yWI',
    'stored DES crypt with fixed salt, got ' || (select pw_hash from ts_ext_pgcrypto.creds where id = 7);
  assert encode((select mac from ts_ext_pgcrypto.creds where id = 5), 'hex')
         = encode(hmac('password', 'ts-key', 'sha256'), 'hex'), 'stored hmac equals recomputed one';

  -- a wrong passphrase is rejected
  begin
    perform pgp_sym_decrypt((select sealed from ts_ext_pgcrypto.creds where id = 1), 'nope');
    assert false, 'pgp_sym_decrypt with a wrong passphrase should have failed';
  exception when others then
    assert sqlerrm like '%Wrong key or corrupt data%', 'wrong passphrase error text, got ' || sqlerrm;
  end;
end $$;

commit;
