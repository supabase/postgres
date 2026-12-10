-- ext_postgres_fdw populate: rows go into the remote table directly; the
-- foreign table sees them through the loopback connection.
-- Guard: loopback needs a password (non-superuser); without PGPASSWORD, report n/a.
\getenv lb_pw PGPASSWORD
\if :{?lb_pw} \else \set lb_pw '' \endif
select (:'lb_pw' = '') as lb_nopw \gset
\if :lb_nopw
  \echo continuity: ext_postgres_fdw not applicable: loopback needs PGPASSWORD (password authentication)
  \quit
\endif
insert into ts_ext_postgres_fdw.remote_orders (id, customer, amount, note) values
  (1, 'acme',    100.50, 'first'),
  (2, 'acme',     20.25, null),
  (3, 'globex',  300.00, 'bulk'),
  (4, 'initech',   5.00, 'tiny'),
  (5, 'globex',   74.75, null);
insert into ts_ext_postgres_fdw.local_customers values
  ('acme', 'pro'), ('globex', 'enterprise'), ('initech', 'free');
