-- Guard: Supabase refuses a major upgrade to 17 or later while pgjwt is
-- installed, although 17 still ships it, so before-major-17.sql removes the
-- extension. Where pgjwt is not installed and the case's own objects are absent,
-- report that and exit successfully (conform.sh's n/a check runs setup.sql, which
-- installs it, so this never hides a case conform.sh should check). If the case
-- schema exists without the extension, the extension was lost: fail.
select exists (select 1 from pg_extension where extname = 'pgjwt') as installed,
       to_regnamespace('ts_ext_pgjwt') is not null as present \gset
\if :installed
\else
  \if :present
    do $$ begin raise exception 'continuity: ext_pgjwt: case objects exist but pgjwt is not installed'; end $$;
  \endif
  \echo continuity: ext_pgjwt not applicable: pgjwt is not installed (removed before a major upgrade)
  \quit
\endif

-- ext_pgjwt touch: new tokens issued next to the old ones, and old ones
-- still verify afterwards. Rolled back.
begin;
set local search_path = ts_ext_pgjwt, extensions, public;
do $$
declare
  t text;
  v record;
begin
  insert into ts_ext_pgjwt.tokens (id, alg, secret, payload, token)
  values (100, 'HS512', 'fresh', '{"sub": "new", "exp": 99999999999}',
          sign('{"sub": "new", "exp": 99999999999}'::json, 'fresh', 'HS512'));
  select token into t from ts_ext_pgjwt.tokens where id = 100;
  select * into v from verify(t, 'fresh', 'HS512');
  assert v.valid and v.payload::jsonb = '{"sub": "new", "exp": 99999999999}', 'newly issued token verifies: ' || t;
  -- a token for one algorithm does not verify under another
  assert not (select valid from verify(t, 'fresh', 'HS256')), 'HS512 token does not verify as HS256';
  -- old tokens verify next to the new one
  assert (select bool_and(vv.valid) from ts_ext_pgjwt.tokens t, lateral verify(t.token, t.secret, t.alg) vv where t.id < 100),
    'tokens issued before still verify';
  -- an expired token is reported invalid
  assert not (select valid from verify(sign('{"sub": "old", "exp": 1}'::json, 'fresh'), 'fresh')), 'expired token is invalid';
  delete from ts_ext_pgjwt.tokens where id = 100;
end $$;
rollback;
