-- ext_dblink populate: rows inserted locally; dblink reads them back over a
-- second connection in verify.
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw \gset
\if :lb_nopw
  \echo continuity: ext_dblink not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
insert into ts_ext_dblink.ledger (id, account, balance) values
  (1, 'alice', 100.00),
  (2, 'bob',    50.50),
  (3, 'carol',   0.00);
