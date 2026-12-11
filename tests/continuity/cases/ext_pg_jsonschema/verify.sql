-- ext_pg_jsonschema verify: read-only. The stored documents still satisfy
-- the schema, the CHECK constraint is still defined and validated, and
-- the validator still evaluates the same schema the same way.
begin transaction read only;
set local search_path = ts_ext_pg_jsonschema, extensions, public;

do $$
declare
  s json := '{"type": "object",
              "properties": {"kind": {"enum": ["click", "view"]},
                             "count": {"type": "integer", "minimum": 0},
                             "tags": {"type": "array", "items": {"type": "string"}, "maxItems": 3}},
              "required": ["kind", "count"],
              "additionalProperties": false}';
begin
  assert (select count(*) from ts_ext_pg_jsonschema.events) = 3, 'events has 3 rows';
  assert (select count(*) from ts_ext_pg_jsonschema.events where jsonb_matches_schema(s, payload)) = 3,
    'every stored document matches the schema';
  assert (select payload ->> 'count' from ts_ext_pg_jsonschema.events where id = 2) = '12', 'stored jsonb readable';

  -- the CHECK constraint exists, is validated and still references the function
  assert (select convalidated from pg_constraint
           where conrelid = 'ts_ext_pg_jsonschema.events'::regclass and conname = 'payload_matches_schema' and contype = 'c'),
    'the CHECK constraint payload_matches_schema exists and is validated';
  assert (select pg_get_constraintdef(oid) from pg_constraint
           where conrelid = 'ts_ext_pg_jsonschema.events'::regclass and conname = 'payload_matches_schema') like '%jsonb_matches_schema(%',
    'the CHECK constraint calls jsonb_matches_schema';

  -- the validator gives the same answers on documents that must keep failing
  assert not jsonb_matches_schema(s, '{"kind": "click"}'), 'missing required property is invalid';
  assert not jsonb_matches_schema(s, '{"kind": "tap", "count": 1}'), 'value outside the enum is invalid';
  assert not jsonb_matches_schema(s, '{"kind": "view", "count": -1}'), 'minimum violated';
  assert not jsonb_matches_schema(s, '{"kind": "view", "count": 1.5}'), 'non-integer count is invalid';
  assert not jsonb_matches_schema(s, '{"kind": "view", "count": 1, "extra": true}'), 'additionalProperties violated';
  assert not jsonb_matches_schema(s, '{"kind": "view", "count": 1, "tags": ["a","b","c","d"]}'), 'maxItems violated';
  assert jsonb_matches_schema(s, '{"kind": "view", "count": 1, "tags": ["a","b","c"]}'), 'maxItems boundary is valid';
end $$;

commit;
