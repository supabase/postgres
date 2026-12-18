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

-- ext_pgjwt exercise: sign/verify known answers and round trips; nothing
-- stored. Expected tokens were cross-checked against an independent HMAC
-- implementation (RFC 7519 / jwt.io example payload, secret "secret").
create schema if not exists extensions;

begin;
set local search_path = public, extensions;
do $$
declare
  payload json := '{"sub":"1234567890","name":"John Doe","iat":1516239022}';
  t text;
  v record;
begin
  -- exact tokens per algorithm
  assert sign(payload, 'secret') = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.XbPfbIHMI6arZ3Y922BhjWgQzWXcXNrz0ogtVhfEd2o',
    'HS256 token (default algorithm), got ' || sign(payload, 'secret');
  assert sign(payload, 'secret', 'HS256') = sign(payload, 'secret'), 'HS256 is the default';
  assert sign(payload, 'secret', 'HS384') = 'eyJhbGciOiJIUzM4NCIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.hO2sthNQUSfvI9ylUdMKDxcrm8jB3KL6Rtkd3FOskL-jVqYh2CK1es8FKCQO8_tW',
    'HS384 token, got ' || sign(payload, 'secret', 'HS384');
  assert sign(payload, 'secret', 'HS512') = 'eyJhbGciOiJIUzUxMiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.wUVS6tazE2N98_J4SH_djkEe1igXPu0qILAvVXCiO6O20gdf5vZ2sYFWX3c-Hy6L4TD47b3DSAAO9XjSqpJfag',
    'HS512 token, got ' || sign(payload, 'secret', 'HS512');

  -- verify: header, payload, validity
  select * into v from verify(sign(payload, 'secret'), 'secret');
  assert v.valid, 'HS256 token verifies';
  assert v.header::jsonb = '{"alg": "HS256", "typ": "JWT"}', 'header, got ' || v.header;
  assert v.payload::jsonb = payload::jsonb, 'payload, got ' || v.payload;
  assert not (select valid from verify(sign(payload, 'secret'), 'wrong')), 'wrong secret fails';
  assert not (select valid from verify(sign(payload, 'secret', 'HS384'), 'secret', 'HS256')), 'algorithm mismatch fails';

  -- round trips for every algorithm, and a non-ASCII payload
  foreach t in array array['HS256', 'HS384', 'HS512'] loop
    select * into v from verify(sign('{"msg": "héllo wörld ✓", "n": [1, 2]}', 'k', t), 'k', t);
    assert v.valid and v.payload::jsonb = '{"msg": "héllo wörld ✓", "n": [1, 2]}', t || ' round trip with non-ascii payload';
  end loop;

  -- exp is enforced
  assert not (select valid from verify(sign('{"exp": 1}', 'k'), 'k')), 'expired token is invalid';
  assert (select valid from verify(sign('{"exp": 99999999999}', 'k'), 'k')), 'unexpired token is valid';

  -- a malformed signature is invalid rather than an error
  assert not (select valid from verify(split_part(sign(payload, 'secret'), '.', 1) || '.' || split_part(sign(payload, 'secret'), '.', 2) || '.AAAA', 'secret')),
    'bad signature is invalid';

  -- helpers
  assert url_encode('\xfbff') = '-_8', 'url_encode uses the url-safe alphabet';
  assert url_decode('-_8') = '\xfbff', 'url_decode';
  assert algorithm_sign('a.b', 'k', 'HS256') = 'j-64Xf4O5ZEXP-qQsHKDtNnvAIHe3v1wxoNRgirN2JQ', 'algorithm_sign known answer';
end $$;
rollback;
