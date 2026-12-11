set role postgres;
create extension pg_stat_monitor with schema extensions;
reset role;

select
  *
from
  pg_stat_monitor
where
  false;
drop extension pg_stat_monitor;
