-- ext_uuid_ossp exercise: pure functions, nothing stored. Name-based UUIDs
-- are deterministic (RFC 4122 appendix examples / well-known values); the
-- time- and random-based generators are checked only by their version and
-- variant bits and by never repeating, never by value.
create schema if not exists extensions;
create extension if not exists "uuid-ossp" with schema extensions;

begin;
set local search_path = public, extensions;
do $$
declare
  u1 uuid;
  u2 uuid;
begin
  -- namespace constants
  assert uuid_nil() = '00000000-0000-0000-0000-000000000000', 'uuid_nil, got ' || uuid_nil();
  assert uuid_ns_dns() = '6ba7b810-9dad-11d1-80b4-00c04fd430c8', 'uuid_ns_dns, got ' || uuid_ns_dns();
  assert uuid_ns_url() = '6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'uuid_ns_url, got ' || uuid_ns_url();
  assert uuid_ns_oid() = '6ba7b812-9dad-11d1-80b4-00c04fd430c8', 'uuid_ns_oid, got ' || uuid_ns_oid();
  assert uuid_ns_x500() = '6ba7b814-9dad-11d1-80b4-00c04fd430c8', 'uuid_ns_x500, got ' || uuid_ns_x500();

  -- name-based: deterministic. v5(DNS, python.org) and v3(DNS, python.org)
  -- are the values from Python's uuid module documentation.
  assert uuid_generate_v5(uuid_ns_dns(), 'python.org') = '886313e1-3b8a-5372-9b90-0c9aee199e5d',
    'uuid_generate_v5(dns, python.org), got ' || uuid_generate_v5(uuid_ns_dns(), 'python.org');
  assert uuid_generate_v3(uuid_ns_dns(), 'python.org') = '6fa459ea-ee8a-3ca4-894e-db77e160355e',
    'uuid_generate_v3(dns, python.org), got ' || uuid_generate_v3(uuid_ns_dns(), 'python.org');
  assert uuid_generate_v5(uuid_ns_url(), 'http://example.com/') = uuid_generate_v5(uuid_ns_url(), 'http://example.com/'),
    'v5 is repeatable';
  assert uuid_generate_v5(uuid_ns_url(), 'a') <> uuid_generate_v5(uuid_ns_dns(), 'a'), 'v5 depends on the namespace';
  assert uuid_generate_v5(uuid_ns_dns(), 'a') <> uuid_generate_v5(uuid_ns_dns(), 'b'), 'v5 depends on the name';
  assert uuid_generate_v3(uuid_ns_dns(), 'python.org') <> uuid_generate_v5(uuid_ns_dns(), 'python.org'), 'v3 differs from v5';
  assert uuid_generate_v5(uuid_nil(), '') = 'e129f27c-5103-5c5c-844b-cdf0a15e160d',
    'v5(nil, empty string), got ' || uuid_generate_v5(uuid_nil(), '');

  -- random and time-based generators: version nibble and RFC 4122 variant
  u1 := uuid_generate_v4();
  u2 := uuid_generate_v4();
  assert substr(u1::text, 15, 1) = '4', 'v4 version nibble in ' || u1;
  assert substr(u1::text, 20, 1) in ('8', '9', 'a', 'b'), 'v4 variant nibble in ' || u1;
  assert u1 <> u2, 'two v4 uuids differ';

  u1 := uuid_generate_v1();
  u2 := uuid_generate_v1();
  assert substr(u1::text, 15, 1) = '1', 'v1 version nibble in ' || u1;
  assert substr(u1::text, 20, 1) in ('8', '9', 'a', 'b'), 'v1 variant nibble in ' || u1;
  assert u1 <> u2, 'two v1 uuids differ';

  u1 := uuid_generate_v1mc();
  assert substr(u1::text, 15, 1) = '1', 'v1mc version nibble in ' || u1;
  -- v1mc uses a random multicast MAC: the multicast bit is the low bit of
  -- the first node octet (chars 25-26 of the text form)
  assert (('x' || substr(u1::text, 25, 2))::bit(8)::int & 1) = 1, 'v1mc has the multicast bit set in ' || u1;
end $$;
rollback;
