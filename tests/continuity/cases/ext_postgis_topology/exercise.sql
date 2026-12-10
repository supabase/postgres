-- ext_postgis_topology exercise (exercise only, see below): postgis_topology.
--
-- On the published images the topology tables and sequence are owned by
-- supabase_admin and `postgres` has no INSERT/USAGE on them, so
-- topology.CreateTopology() fails for postgres ("permission denied for
-- sequence topology_id_seq"). Persistent-state phases (setup/populate/verify)
-- therefore cannot exist yet. This file checks what a customer can rely on
-- today; if the privileges are ever granted it also builds and validates a
-- small topology (rolled back). As postgres on the images, only the
-- read-only part runs.
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create extension if not exists postgis_topology;

begin;
set local search_path = topology, extensions, public;

do $$
declare
  tname text := 'tsx_ext_postgis_topology_' || pg_backend_pid();
  can_write boolean;
  n bigint;
begin
  assert (select extnamespace::regnamespace::text from pg_extension where extname = 'postgis_topology') = 'topology',
         'postgis_topology installs into schema topology';
  assert (select count(*) from information_schema.columns where table_schema = 'topology' and table_name = 'topology'
             and column_name in ('id', 'name', 'srid', 'precision', 'hasz')) = 5, 'topology.topology has its 5 columns';
  assert (select count(*) from information_schema.columns where table_schema = 'topology' and table_name = 'layer'
             and column_name in ('topology_id', 'layer_id', 'schema_name', 'table_name', 'feature_column', 'feature_type', 'level', 'child_id')) = 8,
         'topology.layer has its 8 columns';
  assert (select count(*) from topology.topology where name = tname) = 0, 'topology.topology is readable';
  assert topology.postgis_topology_scripts_installed() is not null, 'postgis_topology_scripts_installed callable';
  assert (select count(*) from pg_proc where pronamespace = 'topology'::regnamespace
             and proname in ('createtopology', 'droptopology', 'topogeo_addlinestring', 'validatetopology', 'addtopogeometrycolumn', 'createtopogeom')) >= 6,
         'core topology functions exist';

  can_write := has_table_privilege('topology.topology', 'insert') and has_table_privilege('topology.layer', 'insert')
           and has_sequence_privilege('topology.topology_id_seq', 'usage') and has_database_privilege(current_database(), 'create');
  if not can_write then
    raise notice 'ext_postgis_topology: postgres cannot write to the topology catalog on this image; read-only checks only';
    return;
  end if;

  -- two squares sharing an edge
  perform topology.createtopology(tname, 4326, 0.000001);
  perform topology.topogeo_addlinestring(tname, 'SRID=4326;LINESTRING(0 0,10 0,10 10,0 10,0 0)'::geometry);
  perform topology.topogeo_addlinestring(tname, 'SRID=4326;LINESTRING(10 0,20 0,20 10,10 10)'::geometry);
  assert (select count(*) from topology.topology where name = tname) = 1, 'topology registered';
  assert (select count(*) from topology.validatetopology(tname)) = 0, 'validatetopology finds no problems';
  execute format('select count(*) from %I.node', tname) into n;
  assert n = 3, 'three nodes, got ' || n;
  execute format('select count(*) from %I.edge_data', tname) into n;
  assert n = 4, 'four edges, got ' || n;
  execute format('select count(*) from %I.face', tname) into n;
  assert n = 3, 'three faces (universe + 2), got ' || n;
  assert (select round(sum(st_area(topology.st_getfacegeometry(tname, f)))::numeric, 6)
            from generate_series(1, 2) f) = 200, 'faces total area 200';
  perform topology.droptopology(tname);
  assert (select count(*) from topology.topology where name = tname) = 0, 'droptopology deregisters it';
end $$;
rollback;
