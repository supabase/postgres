-- extensions.apply_pg_net_grants() creates grant_pg_net_api_access in the same body and
-- calls it in a loop. plpgsql_check does not run the body, so without PRAGMA it reports 42883.
-- Regression for https://github.com/supabase/postgres/issues/2847
begin;
-- an earlier run of the routine leaves the helper behind, which would hide the error
drop function extensions.grant_pg_net_api_access(name, regprocedure[]);
select count(*)::int as plpgsql_check_errors
from plpgsql_check_function('extensions.apply_pg_net_grants()');
rollback;
