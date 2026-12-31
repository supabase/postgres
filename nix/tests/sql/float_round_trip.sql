-- Values returned as text or JSON should identify the same stored row.
\pset format unaligned
\pset tuples_only on
WITH samples AS (
    SELECT 0.1::double precision + 0.2::double precision AS float8_value,
           1.0000001192092896::real AS float4_value
)
SELECT float8_value = float8_value::text::double precision AS float8_text,
       float4_value = float4_value::text::real AS float4_text,
       float8_value = (to_jsonb(float8_value) #>> '{}')::double precision AS float8_json,
       float4_value = (to_jsonb(float4_value) #>> '{}')::real AS float4_json
FROM samples;
