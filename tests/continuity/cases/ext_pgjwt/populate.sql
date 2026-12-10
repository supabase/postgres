-- ext_pgjwt populate: tokens issued by the pgjwt version installed now, one
-- per algorithm. exp is far in the future (year 5138) so they stay valid.
set search_path = ts_ext_pgjwt, extensions, public;

insert into ts_ext_pgjwt.tokens (id, alg, secret, payload, token)
select id, alg, secret, payload, sign(payload::json, secret, alg)
from (values
  (1, 'HS256', 'secret-one',   '{"sub": "user-1", "role": "authenticated", "exp": 99999999999}'),
  (2, 'HS384', 'secret-two',   '{"sub": "user-2", "role": "anon", "exp": 99999999999}'),
  (3, 'HS512', 'secret-three', '{"sub": "user-3", "role": "service_role", "exp": 99999999999}'),
  (4, 'HS256', 'secret-four',  '{"sub": "user-4", "iat": 1516239022, "exp": 99999999999}')
) as v (id, alg, secret, payload);
