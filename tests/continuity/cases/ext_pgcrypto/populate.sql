-- ext_pgcrypto populate: rows built with the pgcrypto version that is
-- installed now (possibly an older one than verify will see). Rows 1-4 use
-- freshly generated salts, so the hashes cannot be literals in verify; rows
-- 5-7 use fixed salts, so their hashes are deterministic literals.
set search_path = ts_ext_pgcrypto, extensions, public;

insert into ts_ext_pgcrypto.creds (id, label, password, pw_hash, mac, sealed)
select id, label, pw,
       crypt(pw, case label when 'bf'   then gen_salt('bf', 6)
                            when 'md5'  then gen_salt('md5')
                            when 'xdes' then gen_salt('xdes')
                            else gen_salt('des') end),
       hmac(pw, 'ts-key', 'sha256'),
       pgp_sym_encrypt(pw, 'ts-passphrase')
from (values (1, 'bf',   'correct horse battery staple'),
             (2, 'md5',  'hunter2'),
             (3, 'xdes', 'p@ssw0rd with spaces'),
             (4, 'des',  'tr0ub4dor')) as v (id, label, pw);

insert into ts_ext_pgcrypto.creds (id, label, password, pw_hash, mac, sealed)
select id, label, pw, crypt(pw, salt), hmac(pw, 'ts-key', 'sha256'), pgp_sym_encrypt(pw, 'ts-passphrase')
from (values (5, 'bf-fixed',  'password', '$2a$06$abcdefghijklmnopqrstuu'),
             (6, 'md5-fixed', 'password', '$1$abcdefgh$'),
             (7, 'des-fixed', 'password', 'ab')) as v (id, label, pw, salt);
