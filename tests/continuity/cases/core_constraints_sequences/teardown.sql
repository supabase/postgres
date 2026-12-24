-- core_constraints_sequences teardown. Safe to run twice; leaves btree_gist alone.
drop schema if exists ts_core_constraints_sequences cascade;
