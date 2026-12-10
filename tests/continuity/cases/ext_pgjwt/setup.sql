-- ext_pgjwt setup: pgjwt in the `extensions` schema (Supabase convention;
-- version chosen by the driver) and a table of issued tokens. No rows.
create schema if not exists extensions;
create extension if not exists pgjwt with schema extensions;

create schema ts_ext_pgjwt;

create table ts_ext_pgjwt.tokens (
  id      int primary key,
  alg     text not null,
  secret  text not null,
  payload text not null,    -- the exact JSON text that was signed
  token   text not null     -- as issued by sign() when populate ran
);
