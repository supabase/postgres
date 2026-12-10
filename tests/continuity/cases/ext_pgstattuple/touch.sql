-- ext_pgstattuple touch: rewrite every row; the live count stays 500 (old
-- versions are dead or reclaimed, never live), so verify.sql still holds.
set search_path = public, extensions;
update ts_ext_pgstattuple.items set tag = tag;
do $$
begin
  assert (select tuple_count from pgstattuple('ts_ext_pgstattuple.items'::regclass)) = 500,
    'tuple_count still 500 after rewriting every row';
end $$;
