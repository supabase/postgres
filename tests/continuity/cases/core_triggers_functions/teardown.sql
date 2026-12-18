-- core_triggers_functions teardown: drops the schema and the hostile function
-- planted in public. Safe to run twice.
drop schema if exists ts_core_triggers_functions cascade;
drop function if exists public.tf_scale(int);
