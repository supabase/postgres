-- ext_pgcrypto exercise: stateless round trips and known-answer tests; no
-- tables, so concurrent runs cannot interfere.
create schema if not exists extensions;

begin;
set local search_path = public, extensions;
do $$
declare
  h text;
  ct bytea;
  k bytea := '\x000102030405060708090a0b0c0d0e0f';
begin
  -- known-answer digests and hmac (FIPS 180 / RFC 4231 case 2)
  assert encode(digest('abc', 'sha256'), 'hex') = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', 'sha256(abc)';
  assert encode(digest('abc', 'sha1'), 'hex') = 'a9993e364706816aba3e25717850c26c9cd0d89d', 'sha1(abc)';
  assert encode(digest('abc', 'md5'), 'hex') = '900150983cd24fb0d6963f7d28e17f72', 'md5(abc)';
  assert length(digest('abc', 'sha512')) = 64, 'sha512 digest is 64 bytes';
  assert encode(hmac('what do ya want for nothing?', 'Jefe', 'sha256'), 'hex')
         = '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843', 'hmac-sha256 RFC 4231 case 2';
  assert hmac('a', 'k', 'sha256') <> hmac('a', 'k2', 'sha256'), 'hmac depends on key';

  -- crypt: round trip with generated salts, and known answers with fixed salts
  h := crypt('s3cret', gen_salt('bf', 5));
  assert h like '$2a$05$%', 'bcrypt hash format, got ' || h;
  assert crypt('s3cret', h) = h, 'bcrypt password verifies';
  assert crypt('s3cret!', h) <> h, 'bcrypt wrong password rejected';
  h := crypt('s3cret', gen_salt('md5'));
  assert h like '$1$%' and crypt('s3cret', h) = h, 'md5-crypt round trip';
  h := crypt('s3cret', gen_salt('xdes'));
  assert crypt('s3cret', h) = h, 'xdes round trip';
  assert crypt('password', '$2a$06$abcdefghijklmnopqrstuu') = '$2a$06$abcdefghijklmnopqrstuuNBpXtlux7FnXJE0fnrtkSXNhdOGmWHu', 'bcrypt known answer';
  assert crypt('password', '$1$abcdefgh$') = '$1$abcdefgh$G//4keteveJp0qb8z2DxG/', 'md5-crypt known answer';
  assert crypt('password', 'ab') = 'abJnggxhB/yWI', 'DES crypt known answer';
  assert gen_salt('bf') <> gen_salt('bf'), 'salts are random';

  -- PGP symmetric: round trips, options, wrong passphrase
  assert pgp_sym_decrypt(pgp_sym_encrypt('hello', 'pw'), 'pw') = 'hello', 'pgp_sym round trip';
  assert pgp_sym_decrypt(pgp_sym_encrypt('hello', 'pw', 'cipher-algo=aes256, compress-algo=1'), 'pw') = 'hello', 'pgp_sym aes256 + compression';
  assert pgp_sym_decrypt_bytea(pgp_sym_encrypt_bytea('\x00ff10', 'pw'), 'pw') = '\x00ff10', 'pgp_sym bytea round trip';
  assert pgp_sym_encrypt('hello', 'pw') <> pgp_sym_encrypt('hello', 'pw'), 'pgp_sym ciphertexts are salted';
  begin
    perform pgp_sym_decrypt(pgp_sym_encrypt('hello', 'pw'), 'wrong');
    assert false, 'pgp_sym_decrypt with the wrong passphrase should have failed';
  exception when others then
    assert sqlerrm like '%Wrong key or corrupt data%', 'wrong passphrase error text, got ' || sqlerrm;
  end;

  -- raw cipher: AES (deterministic) known answer and round trip
  ct := encrypt('secret data', 'key1234567890123', 'aes');
  assert encode(ct, 'hex') = 'cc73d82485b2fa0cd9b4c40f3fc44a1b', 'aes-cbc known answer, got ' || encode(ct, 'hex');
  assert convert_from(decrypt(ct, 'key1234567890123', 'aes'), 'utf8') = 'secret data', 'aes round trip';
  ct := encrypt_iv('x', k, '\x0f0e0d0c0b0a09080706050403020100', 'aes');
  assert decrypt_iv(ct, k, '\x0f0e0d0c0b0a09080706050403020100', 'aes') = 'x', 'aes with iv round trip';

  -- randomness: lengths only
  assert length(gen_random_bytes(32)) = 32, 'gen_random_bytes(32) length';
  assert length(gen_random_bytes(1)) = 1, 'gen_random_bytes(1) length';
  assert gen_random_uuid()::text ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$', 'gen_random_uuid is a v4 uuid';
end $$;
rollback;
