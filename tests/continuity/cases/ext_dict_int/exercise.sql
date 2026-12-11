-- ext_dict_int exercise: dict_int text search dictionary created in a private schema.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
begin;
select 'tsx_ext_dict_int_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create text search dictionary d_trunc (template = intdict_template, maxlen = 4, rejectlong = false);
create text search dictionary d_reject (template = intdict_template, maxlen = 4, rejectlong = true);
create text search dictionary d_abs (template = intdict_template, absval = true);
do $$
begin
  assert ts_lexize('d_trunc', '123456789') = '{1234}', 'maxlen truncates, got ' || ts_lexize('d_trunc', '123456789');
  assert ts_lexize('d_trunc', '1234') = '{1234}', 'short number kept';
  assert ts_lexize('d_reject', '123456789') = '{}', 'rejectlong drops long numbers, got ' || ts_lexize('d_reject', '123456789');
  assert ts_lexize('d_reject', '1234') = '{1234}', 'rejectlong keeps short numbers';
  assert ts_lexize('d_abs', '-12') = '{12}', 'absval strips the sign, got ' || ts_lexize('d_abs', '-12');
end $$;
create text search configuration tsx_int_cfg (copy = simple);
alter text search configuration tsx_int_cfg alter mapping for int, uint with d_trunc;
do $$
begin
  assert to_tsvector('tsx_int_cfg', '99999999') = to_tsvector('simple', '9999'), 'configuration maps numbers through the dictionary, got ' || to_tsvector('tsx_int_cfg', '99999999');
end $$;
rollback;
