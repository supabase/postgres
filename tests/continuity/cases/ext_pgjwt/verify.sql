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

-- ext_pgjwt verify: read-only. Tokens issued by populate (possibly by an
-- older pgjwt) still verify with the current one, and signing is still
-- byte-for-byte the same as an independent HMAC implementation produced.
begin transaction read only;
set local search_path = ts_ext_pgjwt, extensions, public;

do $$
declare
  r record;
  v record;
begin
  assert (select count(*) from ts_ext_pgjwt.tokens) = 4, 'tokens has 4 rows';

  for r in select * from ts_ext_pgjwt.tokens order by id loop
    select * into v from verify(r.token, r.secret, r.alg);
    assert v.valid, format('stored token %s (%s) verifies', r.id, r.alg);
    assert v.payload::jsonb = r.payload::jsonb, format('stored token %s payload round-trips, got %s', r.id, v.payload);
    assert v.header::jsonb = jsonb_build_object('alg', r.alg, 'typ', 'JWT'), format('stored token %s header, got %s', r.id, v.header);
    assert not (select valid from verify(r.token, r.secret || 'x', r.alg)), format('stored token %s fails with a wrong secret', r.id);
    -- signing the same payload again gives the identical token (deterministic)
    assert sign(r.payload::json, r.secret, r.alg) = r.token, format('re-signing the payload reproduces stored token %s', r.id);
    -- a tampered signature does not verify
    assert not (select valid from verify(left(r.token, length(r.token) - 2) || 'AA', r.secret, r.alg)),
      format('tampered token %s does not verify', r.id);
  end loop;

  -- known answer: the jwt.io example token (HS256, secret "secret")
  assert (select valid from verify('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.XbPfbIHMI6arZ3Y922BhjWgQzWXcXNrz0ogtVhfEd2o', 'secret')),
    'the jwt.io example token verifies';
end $$;

commit;
