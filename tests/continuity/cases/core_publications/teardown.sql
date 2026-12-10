-- core_publications teardown: idempotent; the publications are database-global
-- so drop them explicitly.
drop publication if exists ts_core_publications_main;
drop publication if exists ts_core_publications_filtered;
drop publication if exists ts_core_publications_root;
drop schema if exists ts_core_publications cascade;
