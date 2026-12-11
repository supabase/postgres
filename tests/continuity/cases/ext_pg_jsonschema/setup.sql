-- ext_pg_jsonschema setup: pg_jsonschema in the `extensions` schema (Supabase
-- convention; version chosen by the driver) and a table whose CHECK
-- constraint calls it (resolved through search_path, so it works wherever the
-- extension lives). No rows.
create schema if not exists extensions;
create extension if not exists pg_jsonschema with schema extensions;

set search_path = ts_ext_pg_jsonschema, extensions, public;

create schema ts_ext_pg_jsonschema;

create table ts_ext_pg_jsonschema.events (
  id      int primary key,
  payload jsonb not null,
  constraint payload_matches_schema check (jsonb_matches_schema(
    '{"type": "object",
      "properties": {"kind": {"enum": ["click", "view"]},
                     "count": {"type": "integer", "minimum": 0},
                     "tags": {"type": "array", "items": {"type": "string"}, "maxItems": 3}},
      "required": ["kind", "count"],
      "additionalProperties": false}', payload))
);
