-- ext_pgcrypto setup: pgcrypto in the `extensions` schema (Supabase
-- convention; the version is chosen by the driver) and one table for values
-- derived by populate, which verify re-checks. No rows.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create schema ts_ext_pgcrypto;

create table ts_ext_pgcrypto.creds (
  id       int primary key,
  label    text  not null,
  password text  not null,   -- the plaintext, kept so verify can re-check it
  pw_hash  text  not null,   -- crypt() output, algorithm per label
  mac      bytea not null,   -- hmac(password, 'ts-key', 'sha256')
  sealed   bytea not null    -- pgp_sym_encrypt(password, 'ts-passphrase')
);
