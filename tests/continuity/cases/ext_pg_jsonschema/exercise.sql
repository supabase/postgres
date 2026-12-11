-- ext_pg_jsonschema exercise: the validation functions on literal documents;
-- nothing stored.
create schema if not exists extensions;

begin;
set local search_path = public, extensions;
do $$
declare
  s json := '{"type": "object",
              "properties": {"n": {"type": "integer", "minimum": 1}, "s": {"type": "string", "maxLength": 3}},
              "required": ["n"],
              "additionalProperties": false}';
begin
  -- jsonb_matches_schema (json schema, jsonb instance)
  assert jsonb_matches_schema(s, '{"n": 2, "s": "ab"}'), 'valid jsonb document';
  assert jsonb_matches_schema(s, '{"n": 1}'), 'optional property may be absent';
  assert not jsonb_matches_schema(s, '{"n": 0}'), 'minimum violated';
  assert not jsonb_matches_schema(s, '{"s": "ab"}'), 'required property missing';
  assert not jsonb_matches_schema(s, '{"n": 2, "s": "abcd"}'), 'maxLength violated';
  assert not jsonb_matches_schema(s, '{"n": "2"}'), 'wrong type';
  assert not jsonb_matches_schema(s, '{"n": 2, "z": 1}'), 'additional property';
  assert not jsonb_matches_schema(s, '[1]'), 'array is not an object';

  -- json_matches_schema (json schema, json instance)
  assert json_matches_schema(s, '{"n": 2, "s": "ab"}'), 'valid json document';
  assert not json_matches_schema(s, '{"n": 0}'), 'json: minimum violated';
  assert json_matches_schema('{"type": "string"}', '"x"'), 'scalar schema accepts a string';
  assert not json_matches_schema('{"type": "string"}', '1'), 'scalar schema rejects a number';
  assert jsonb_matches_schema('{"type": "array", "items": {"type": "integer"}, "uniqueItems": true}', '[1, 2, 3]'), 'array of unique integers';
  assert not jsonb_matches_schema('{"type": "array", "items": {"type": "integer"}, "uniqueItems": true}', '[1, 1]'), 'uniqueItems violated';
  assert jsonb_matches_schema('{"type": ["string", "null"]}', 'null'), 'type union accepts null';
  assert jsonb_matches_schema('{"oneOf": [{"type": "integer"}, {"type": "string"}]}', '"a"'), 'oneOf';

  -- an invalid schema raises rather than answering
  begin
    perform jsonb_matches_schema('{"type": "nonsense"}', '{}');
    assert false, 'an invalid schema should raise';
  exception when others then
    assert sqlerrm like 'Invalid schema:%', 'invalid schema error text, got ' || sqlerrm;
  end;

  -- schema checks and error listing, where this version provides them
  if to_regproc('extensions.jsonschema_is_valid') is not null then
    assert jsonschema_is_valid(s), 'a valid schema is reported valid';
    assert not jsonschema_is_valid('{"type": "nonsense"}'), 'an invalid schema is reported invalid';
  end if;
  if to_regproc('extensions.jsonschema_validation_errors') is not null then
    assert cardinality(jsonschema_validation_errors(s, '{"n": 2}')) = 0, 'no validation errors for a valid document';
    assert cardinality(jsonschema_validation_errors(s, '{"n": 0}')) >= 1, 'validation errors for an invalid document';
  end if;
end $$;
rollback;
