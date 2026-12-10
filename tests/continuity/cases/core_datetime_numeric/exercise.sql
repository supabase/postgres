-- core_datetime_numeric exercise: stateless date/time and numeric behaviour.
-- Everything is a literal expectation and every zone is named explicitly (the
-- session TimeZone/DateStyle/IntervalStyle are pinned with set_config, locally
-- to the transaction). Only settled, past transitions are used (2020-2024), so
-- a tzdata update between minor releases should not move them. What this is
-- meant to catch after an upgrade or image change: missing/renamed zones or
-- tzdata files (New_York, Kolkata, Lord_Howe), changed DST gap/overlap
-- resolution, month-end interval arithmetic, to_char/to_timestamp formatting,
-- numeric rounding/scale/NaN/Infinity rules, integer overflow checks, and
-- bit/bytea functions. No stored data; nothing is left behind.
begin;

-- Time zones, DST and instants
do $$
declare
  r record;
  n int;
begin
  perform set_config('timezone', 'UTC', true);
  perform set_config('datestyle', 'ISO, MDY', true);
  perform set_config('intervalstyle', 'postgres', true);

  -- the three zones must exist (a minimal tzdata install would lack them)
  assert (select count(*) from pg_timezone_names where name in ('America/New_York', 'Asia/Kolkata', 'Australia/Lord_Howe', 'UTC', 'Europe/London')) = 5, 'named zones are available';

  -- spring forward 2024-03-10 (02:00 EST -> 03:00 EDT): 02:30 does not exist and is read as EST (+1h)
  assert (timestamp '2024-03-10 02:30:00' at time zone 'America/New_York') = timestamptz '2024-03-10 07:30:00+00', 'nonexistent local time is read with the pre-transition offset';
  assert (timestamp '2024-03-10 01:59:59' at time zone 'America/New_York') = timestamptz '2024-03-10 06:59:59+00', 'last second before the gap (EST)';
  assert (timestamp '2024-03-10 03:00:00' at time zone 'America/New_York') = timestamptz '2024-03-10 07:00:00+00', 'first second after the gap (EDT)';
  -- fall back 2024-11-03 (02:00 EDT -> 01:00 EST): 01:30 happens twice; PG picks standard time
  assert (timestamp '2024-11-03 01:30:00' at time zone 'America/New_York') = timestamptz '2024-11-03 06:30:00+00', 'ambiguous local time resolves to standard time';
  assert (timestamptz '2024-11-03 05:30:00+00' at time zone 'America/New_York') = timestamp '2024-11-03 01:30:00', 'the first 01:30 (EDT) is reachable from UTC';
  assert (timestamptz '2024-11-03 06:30:00+00' at time zone 'America/New_York') = timestamp '2024-11-03 01:30:00', 'the second 01:30 (EST) is reachable from UTC';
  assert (timestamptz '2024-03-10 06:59:59+00' at time zone 'America/New_York') = timestamp '2024-03-10 01:59:59', 'UTC to local before the gap';
  assert (timestamptz '2024-03-10 07:00:00+00' at time zone 'America/New_York') = timestamp '2024-03-10 03:00:00', 'UTC to local after the gap';

  -- an interval of "1 day" is calendar-aware in a zone; "24 hours" is not
  perform set_config('timezone', 'America/New_York', true);
  assert (timestamptz '2024-03-09 12:00' + interval '1 day') = timestamptz '2024-03-10 12:00-04', '+1 day across spring forward keeps local noon';
  assert (timestamptz '2024-03-09 12:00' + interval '24 hours') = timestamptz '2024-03-10 13:00-04', '+24 hours across spring forward is 13:00 local';
  assert (timestamptz '2024-11-02 12:00' + interval '1 day') = timestamptz '2024-11-03 12:00-05', '+1 day across fall back keeps local noon';
  assert (timestamptz '2024-11-03 12:00-05' - timestamptz '2024-11-02 12:00-04') = interval '25:00:00', 'fall-back day is 25 hours long';
  assert (timestamptz '2024-03-11 12:00-04' - timestamptz '2024-03-10 12:00-04') = interval '24:00:00', 'ordinary day is 24 hours';
  assert (timestamptz '2024-03-10 12:00-04' - timestamptz '2024-03-09 12:00-05') = interval '23:00:00', 'spring-forward day is 23 hours';
  assert (select count(*) from generate_series(timestamptz '2024-03-10 00:00', timestamptz '2024-03-11 00:00', interval '1 hour')) = 24, 'hourly series over spring forward: 23 hours + endpoint';
  assert (select count(*) from generate_series(timestamptz '2024-11-03 00:00', timestamptz '2024-11-04 00:00', interval '1 hour')) = 26, 'hourly series over fall back: 25 hours + endpoint';
  select array_agg(extract(hour from g)::int order by g) into r from generate_series(timestamptz '2024-03-09 00:00', timestamptz '2024-03-12 00:00', interval '1 day') g;
  assert r.array_agg = array[0, 0, 0, 0], 'daily series stays at local midnight through the DST change: ' || r.array_agg::text;
  assert (select array_agg(g at time zone 'UTC' order by g) from generate_series(timestamptz '2024-03-09 00:00', timestamptz '2024-03-11 00:00', interval '1 day') g)
         = array[timestamp '2024-03-09 05:00', timestamp '2024-03-10 05:00', timestamp '2024-03-11 04:00'], 'daily series offsets in UTC';
  assert date_trunc('day', timestamptz '2024-03-10 15:00+00') = timestamptz '2024-03-10 00:00-05', 'date_trunc day in the session zone';
  assert date_trunc('day', timestamptz '2024-03-11 03:00+00') = timestamptz '2024-03-10 00:00-05', 'date_trunc day just after UTC midnight is still the previous local day';
  assert date_trunc('hour', timestamptz '2024-03-10 07:45+00') = timestamptz '2024-03-10 03:00-04', 'date_trunc hour just after the gap';
  assert date_trunc('month', timestamptz '2024-04-15 12:00+00') = timestamptz '2024-04-01 00:00-04', 'date_trunc month crosses DST offsets';
  assert date_trunc('day', timestamptz '2024-03-10 15:00+00', 'Asia/Kolkata') = timestamptz '2024-03-09 18:30+00', 'date_trunc day with an explicit zone argument';
  assert date_trunc('week', timestamptz '2024-03-13 12:00+00', 'UTC') = timestamptz '2024-03-11 00:00+00', 'date_trunc week starts on Monday';
  assert to_char(timestamptz '2024-07-04 16:00+00', 'YYYY-MM-DD HH24:MI TZ OF') = '2024-07-04 12:00 EDT -04', 'to_char with TZ and OF in New_York summer';
  assert to_char(timestamptz '2024-01-04 16:00+00', 'YYYY-MM-DD HH24:MI TZ OF') = '2024-01-04 11:00 EST -05', 'to_char in New_York winter';
  assert extract(epoch from timestamptz '2024-03-10 03:00') = 1710054000, 'epoch of 03:00 EDT on 2024-03-10';
  assert extract(timezone_hour from timestamptz '2024-07-04 12:00') = -4 and extract(timezone from timestamptz '2024-07-04 12:00') = -14400, 'extract timezone parts (EDT)';
  assert (timestamptz '2024-07-04 12:00' at time zone 'UTC') = timestamp '2024-07-04 16:00', 'AT TIME ZONE UTC from the session zone';
  assert (timestamptz '2024-07-04 12:00' at time zone 'Europe/London') = timestamp '2024-07-04 17:00', 'London summer (BST)';
  assert (timestamptz '2024-07-04 12:00' at time zone interval '-03:30') = timestamp '2024-07-04 12:30', 'AT TIME ZONE with an interval offset';
  assert (timestamptz '2024-07-04 12:00' at time zone 'EST') = timestamp '2024-07-04 11:00', 'AT TIME ZONE with a fixed abbreviation does not apply DST';

  -- Asia/Kolkata: +05:30 all year; no DST
  perform set_config('timezone', 'Asia/Kolkata', true);
  assert (timestamptz '2024-01-01 00:00+00' at time zone 'Asia/Kolkata') = timestamp '2024-01-01 05:30', 'Kolkata winter';
  assert (timestamptz '2024-07-01 00:00+00' at time zone 'Asia/Kolkata') = timestamp '2024-07-01 05:30', 'Kolkata summer';
  assert timestamptz '2024-07-01 00:00+00' = timestamptz '2024-07-01 05:30+05:30', 'offset literal agrees with the instant';
  assert (select current_setting('timezone')) = 'Asia/Kolkata', 'timezone setting round trip';
  assert extract(timezone_minute from timestamptz '2024-07-01 00:00+00') = 30, 'timezone_minute is 30';
  assert to_char(timestamptz '2024-07-01 00:00+00', 'HH24:MI TZH:TZM') = '05:30 +05:30', 'to_char TZH:TZM';
  assert date_trunc('day', timestamptz '2024-07-01 20:00+00') = timestamptz '2024-07-02 00:00+05:30', 'Kolkata day boundary is 18:30 UTC';

  -- Australia/Lord_Howe: DST is 30 minutes (+10:30 winter, +11 summer); settled since 2008
  perform set_config('timezone', 'UTC', true);
  assert (timestamptz '2024-01-15 12:00+00' at time zone 'Australia/Lord_Howe') = timestamp '2024-01-15 23:00', 'Lord Howe summer is +11';
  assert (timestamptz '2024-07-15 12:00+00' at time zone 'Australia/Lord_Howe') = timestamp '2024-07-15 22:30', 'Lord Howe winter is +10:30';
  -- DST ended 2024-04-07 02:00 local (+11) -> 01:30 (+10:30): a 30-minute step
  assert (timestamptz '2024-04-06 14:59+00' at time zone 'Australia/Lord_Howe') = timestamp '2024-04-07 01:59', 'Lord Howe a minute before the end of DST (+11)';
  assert (timestamptz '2024-04-06 15:00+00' at time zone 'Australia/Lord_Howe') = timestamp '2024-04-07 01:30', 'at 02:00 DST the clock steps back only 30 minutes to 01:30 (+10:30)';
  assert (timestamptz '2024-04-06 15:30+00' at time zone 'Australia/Lord_Howe') = timestamp '2024-04-07 02:00', 'and the local 01:30-02:00 half hour is lived twice';
  assert (select utc_offset from pg_timezone_names where name = 'Australia/Lord_Howe') in (interval '10:30', interval '11:00'), 'Lord Howe offset in pg_timezone_names is one of the two';
  assert (select count(*) from generate_series(timestamptz '2024-01-01', timestamptz '2024-12-31', interval '1 month')) = 12, 'monthly series over a year';

  -- bad zone names are refused, not ignored
  begin
    perform timestamptz '2024-01-01 00:00' at time zone 'Not/AZone';
    assert false, 'unknown zone must raise';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform set_config('timezone', 'Mars/Olympus', true);
    assert false, 'unknown timezone setting must raise';
  exception when invalid_parameter_value then null;
  end;
end $$;

-- Dates, intervals, formatting
do $$
begin
  perform set_config('timezone', 'UTC', true);
  perform set_config('datestyle', 'ISO, MDY', true);
  perform set_config('intervalstyle', 'postgres', true);

  -- month-end arithmetic
  assert date '2024-01-31' + interval '1 month' = timestamp '2024-02-29', 'Jan 31 + 1 month clamps to Feb 29 (leap year)';
  assert date '2023-01-31' + interval '1 month' = timestamp '2023-02-28', 'Jan 31 + 1 month clamps to Feb 28';
  assert date '2024-03-31' - interval '1 month' = timestamp '2024-02-29', 'Mar 31 - 1 month';
  assert date '2024-01-31' + interval '1 month' + interval '1 month' = timestamp '2024-03-29', 'month steps are not associative at month end';
  assert date '2024-01-31' + interval '2 months' = timestamp '2024-03-31', 'but +2 months is';
  assert date '2024-02-29' + interval '1 year' = timestamp '2025-02-28', 'leap day + 1 year';
  assert date '2024-02-29' - interval '1 year' = timestamp '2023-02-28', 'leap day - 1 year';
  assert date '2024-03-01' - date '2024-02-01' = 29, 'date - date is an integer number of days';
  assert date '2024-12-31' - date '2024-01-01' = 365, 'days in a leap year minus one';
  assert date '2024-01-31' + 30 = date '2024-03-01', 'date + integer days';
  assert (date '2024-01-31' + interval '1 month 1 day') = timestamp '2024-03-01', 'month is applied before days';
  assert age(timestamp '2024-03-31', timestamp '2024-02-29') = interval '1 mon 2 days', 'age month-end: ' || age(timestamp '2024-03-31', timestamp '2024-02-29')::text;
  assert age(timestamp '2024-03-01', timestamp '2024-01-31') = interval '1 mon 1 day', 'age Jan 31 -> Mar 1';
  assert age(timestamp '2024-06-15', timestamp '2000-01-15')::text = '24 years 5 mons', 'age in whole years and months';
  assert interval '30 days' = interval '1 month' and interval '1 month' < interval '31 days', 'month compares as 30 days';
  assert justify_days(interval '65 days')::text = '2 mons 5 days', 'justify_days';
  assert justify_hours(interval '50 hours')::text = '2 days 02:00:00', 'justify_hours';
  assert justify_interval(interval '1 mon -1 hour')::text = '29 days 23:00:00', 'justify_interval';
  assert make_interval(years => 1, months => 2, days => 3, hours => 4, secs => 5.5)::text = '1 year 2 mons 3 days 04:00:05.5', 'make_interval';
  assert make_interval(weeks => 2)::text = '14 days', 'make_interval weeks';
  assert make_interval(0, 0, 0, 0, 100, 0, 0)::text = '100:00:00', 'make_interval positional hours';
  assert make_interval(mins => 90)::text = '01:30:00', 'make_interval mins';
  assert make_date(2024, 2, 29) = date '2024-02-29' and make_timestamptz(2024, 3, 10, 12, 0, 0, 'UTC') = timestamptz '2024-03-10 12:00+00', 'make_date / make_timestamptz';
  assert (interval '1 day 02:03:04' * 2)::text = '2 days 04:06:08', 'interval * 2';
  assert (interval '1 mon' / 2)::text = '15 days', 'interval / 2 spills month into days';
  assert extract(epoch from interval '1 day 2 hours') = 93600, 'epoch of interval';
  assert extract(month from interval '14 months') = 2 and extract(year from interval '14 months') = 1, 'extract from interval';
  assert interval '1 year 2 mons 3 days 04:05:06'::text = '1 year 2 mons 3 days 04:05:06', 'interval text round trip';
  assert (select set_config('intervalstyle', 'iso_8601', true)) = 'iso_8601' and interval '1 year 2 mons 3 days 04:05:06'::text = 'P1Y2M3DT4H5M6S', 'iso_8601 interval style';
  assert (select set_config('intervalstyle', 'postgres', true)) = 'postgres', 'restore interval style';

  -- extract / date_part
  assert extract(dow from date '2024-03-10') = 0 and extract(isodow from date '2024-03-10') = 7, 'Sunday: dow 0, isodow 7';
  assert extract(week from date '2024-12-30') = 1 and extract(isoyear from date '2024-12-30') = 2025, 'ISO week 1 of 2025 starts 2024-12-30';
  assert extract(week from date '2021-01-03') = 53 and extract(isoyear from date '2021-01-03') = 2020, 'ISO week 53 of 2020';
  assert extract(doy from date '2024-12-31') = 366 and extract(quarter from date '2024-11-05') = 4, 'doy and quarter';
  assert extract(julian from date '2024-03-10') = 2460380, 'julian day number';
  assert extract(epoch from timestamptz '2000-01-01 00:00+00') = 946684800, 'epoch';
  assert extract(second from timestamp '2024-01-01 00:00:01.250') = 1.250, 'seconds with fraction';
  assert extract(millisecond from timestamp '2024-01-01 00:00:01.250') = 1250.000, 'milliseconds';
  assert date_part('year', date '2024-06-15') = 2024, 'date_part';
  assert date_trunc('quarter', timestamp '2024-08-17 13:14:15') = timestamp '2024-07-01', 'date_trunc quarter';
  assert date_trunc('minute', timestamp '2024-08-17 13:14:59.999') = timestamp '2024-08-17 13:14', 'date_trunc minute';
  assert date_trunc('year', timestamp '2024-08-17 13:14:15') = timestamp '2024-01-01', 'date_trunc year';
  assert date_trunc('decade', timestamp '2024-08-17') = timestamp '2020-01-01' and date_trunc('century', timestamp '2024-08-17') = timestamp '2001-01-01', 'decade and century';

  -- to_char / to_timestamp / to_date
  assert to_char(timestamp '2024-03-10 14:05:09.123', 'YYYY-MM-DD HH24:MI:SS.MS') = '2024-03-10 14:05:09.123', 'to_char ISO-like';
  assert to_char(timestamp '2024-03-10 14:05:09.123', 'Dy Mon DD HH12:MI:SS AM') = 'Sun Mar 10 02:05:09 PM', 'to_char names and 12 hour clock';
  assert to_char(date '2024-12-30', 'IYYY-IW-ID') = '2025-01-1', 'to_char ISO year/week/day';
  assert to_char(date '2024-03-10', 'FMDay, FMMonth DD') = 'Sunday, March 10', 'to_char FM modifier';
  assert to_char(date '2024-03-10', 'DDD Q WW W CC') = '070 1 10 2 21', 'to_char day of year, quarter, week, century';
  assert to_char(timestamp '2024-03-10 00:00:00', 'HH12:MI AM') = '12:00 AM', 'midnight on a 12 hour clock';
  assert to_char(timestamp '0044-03-15 BC' , 'YYYY-MM-DD BC') = '0044-03-15 BC', 'BC dates';
  assert to_char(interval '1 day 2 hours 3 mins', 'HH24:MI') = '02:03', 'to_char on an interval does not fold days into hours';
  assert to_timestamp('2024-03-10 14:15', 'YYYY-MM-DD HH24:MI') = timestamptz '2024-03-10 14:15+00', 'to_timestamp in a UTC session';
  assert to_timestamp(0) = timestamptz '1970-01-01 00:00+00' and to_timestamp(1710054000) = timestamptz '2024-03-10 07:00+00', 'to_timestamp(double)';
  assert to_timestamp(1710054000.5) = timestamptz '2024-03-10 07:00:00.5+00', 'fractional epoch';
  assert to_timestamp('2024-03-10 14:15 +0530', 'YYYY-MM-DD HH24:MI TZHTZM') = timestamptz '2024-03-10 08:45+00', 'to_timestamp with an offset';
  assert to_date('15 Mar 2024', 'DD Mon YYYY') = date '2024-03-15', 'to_date';
  assert to_date('20240315', 'YYYYMMDD') = date '2024-03-15', 'to_date compact';
  assert to_date('2024-060', 'YYYY-DDD') = date '2024-02-29', 'to_date day of year';
  begin
    perform to_date('2024-02-30', 'YYYY-MM-DD');
    assert false, 'Feb 30 must raise';
  exception when datetime_field_overflow then null;
  end;
  begin
    perform date '2023-02-29';
    assert false, 'Feb 29 2023 must raise';
  exception when datetime_field_overflow then null;
  end;
  begin
    perform timestamp '2024-13-01 00:00';
    assert false, 'month 13 must raise';
  exception when datetime_field_overflow or invalid_datetime_format then null;
  end;
  assert timestamp 'infinity' > timestamp '9999-12-31' and timestamp '-infinity' < timestamp '4713-01-01 BC', 'infinite timestamps order at the ends';
  assert 'infinity'::date::text = 'infinity' and ('infinity'::timestamptz + interval '1 day')::text = 'infinity', 'infinity absorbs arithmetic';
  assert date '2024-02-29' < date '2024-03-01' and (date '2024-03-10', date '2024-03-12') overlaps (date '2024-03-11', date '2024-03-13'), 'OVERLAPS';
  assert daterange('2024-01-01', '2024-02-01') @> date '2024-01-31' and not daterange('2024-01-01', '2024-02-01') @> date '2024-02-01', 'daterange is half-open';
  assert upper(daterange('2024-01-01', '2024-01-31', '[]')) = date '2024-02-01', 'inclusive daterange canonicalises to half-open';
  assert (select count(*) from generate_series(date '2024-01-01', date '2024-12-31', interval '1 day')) = 366, 'daily series over a leap year';
  assert (select array_agg(d::date order by d) from generate_series(timestamp '2024-01-31', timestamp '2024-04-30', interval '1 month') d)
         = array[date '2024-01-31', date '2024-02-29', date '2024-03-29', date '2024-04-29'], 'month-step series compounds the clamping: Jan 31, Feb 29, Mar 29, Apr 29';
end $$;

-- Numeric
do $$
declare
  n numeric;
begin
  -- rounding is half away from zero for numeric
  assert round(2.5::numeric) = 3 and round(-2.5::numeric) = -3 and round(0.5::numeric) = 1 and round(1.5::numeric) = 2, 'numeric round half away from zero';
  assert round(1.005::numeric, 2) = 1.01 and round(2.675::numeric, 2) = 2.68, 'numeric round is exact decimal (unlike float)';
  assert round(1234.5678::numeric, -2) = 1200 and round(1250::numeric, -2) = 1300 and round(-1250::numeric, -2) = -1300, 'negative scale rounding';
  assert trunc(-2.9::numeric) = -2 and ceil(-2.1::numeric) = -2 and floor(-2.1::numeric) = -3, 'trunc/ceil/floor';
  assert trunc(1234.5678::numeric, 2) = 1234.56, 'trunc with scale';
  assert 1.005::numeric(10, 2) = 1.01 and 2.5::numeric(10, 0) = 3 and (-2.5)::numeric(10, 0) = -3, 'numeric(p,s) cast rounds half away from zero';
  assert scale(1.2300::numeric) = 4 and scale(100::numeric) = 0, 'scale()';
  assert min_scale(1.2300::numeric) = 2 and trim_scale(1.2300::numeric)::text = '1.23', 'min_scale / trim_scale';
  assert (1.10::numeric + 2.205::numeric)::text = '3.305' and (1.10::numeric * 2.0::numeric)::text = '2.200', 'result scales: add takes the max, multiply the sum';
  assert (1::numeric / 3)::text = '0.33333333333333333333', 'division yields 20 significant digits';
  assert (2::numeric / 3)::text = '0.66666666666666666667', 'division rounds the last digit';
  assert (10::numeric / 4)::text = '2.5000000000000000', 'division scale';
  assert div(-7::numeric, 2) = -3 and mod(-7::numeric, 2) = -1 and (-7::numeric % 3) = -1, 'div truncates toward zero; mod takes the dividend sign';
  assert (-7 % 3) = -1 and (7 % -3) = 1 and div(7, -2) = -3, 'integer mod and div';
  assert gcd(12, 18) = 6 and lcm(4, 6) = 12 and gcd(-12, 18) = 6, 'gcd / lcm';
  assert power(2::numeric, 100) = 1267650600228229401496703205376::numeric, 'exact big power (compared by value: the result scale differs between PG15 and PG16+)';
  assert (0::numeric ^ 0) = 1 and sqrt(16::numeric) = 4 and sqrt(2::numeric)::text = '1.414213562373095', 'power/sqrt: ' || sqrt(2::numeric)::text;
  assert (select sum(x) from (values (0.1::numeric), (0.2), (0.3)) v (x)) = 0.6 and (select sum(x) from (values (0.1::float8), (0.2), (0.3)) v (x)) <> 0.6, 'numeric sums are exact, float8 sums are not';
  assert (select avg(x) from (values (1::numeric), (2), (4)) v (x))::text = '2.3333333333333333', 'avg numeric scale: ' || (select avg(x) from (values (1::numeric), (2), (4)) v (x))::text;
  assert 123456789012345678901234567890::numeric * 987654321098765432109876543210::numeric = 121932631137021795226185032733622923332237463801111263526900::numeric, 'big multiplication is exact';
  assert (999999999999999999999999::numeric + 1)::text = '1000000000000000000000000', 'no overflow in unconstrained numeric';
  assert width_bucket(5.35, 0.024, 10.06, 5) = 3, 'width_bucket';
  assert (1e-10::numeric)::text = '0.0000000001' and (1e10::numeric)::text = '10000000000', 'no exponent notation for numeric text';
  assert (12345.6789::numeric(8, 2))::text = '12345.68', 'numeric(8,2)';
  assert (-0.0::numeric)::text = '0.0', 'negative zero numeric prints as zero';

  -- NaN and Infinity
  assert 'NaN'::numeric = 'NaN'::numeric and 'NaN'::numeric > 1e1000::numeric, 'numeric NaN equals itself and sorts above every number';
  assert 'Infinity'::numeric > 1e1000::numeric and '-Infinity'::numeric < -1e1000::numeric and 'NaN'::numeric > 'Infinity'::numeric, 'numeric infinities';
  assert ('NaN'::numeric + 1)::text = 'NaN' and ('Infinity'::numeric + 1)::text = 'Infinity' and ('Infinity'::numeric - 'Infinity'::numeric)::text = 'NaN', 'NaN/Infinity arithmetic';
  assert round('Infinity'::numeric)::text = 'Infinity' and round('NaN'::numeric)::text = 'NaN', 'round of non-finite';
  assert 'NaN'::float8 = 'NaN'::float8 and 'NaN'::float8 > 'Infinity'::float8 and 'Infinity'::float8 > 1e308::float8, 'float8 NaN and Infinity ordering';
  assert (select array_agg(x order by x) from (values ('NaN'::float8), (1), ('-Infinity'), ('Infinity'), (null)) v (x))::text = '{-Infinity,1,Infinity,NaN,NULL}', 'float8 sort order: ' || (select array_agg(x order by x) from (values ('NaN'::float8), (1), ('-Infinity'), ('Infinity'), (null)) v (x))::text;
  assert isfinite(timestamp 'infinity') is false and isfinite(timestamp '2024-01-01'), 'isfinite';

  -- floats only through rounding / to_char, never raw text
  assert round((0.1::float8 + 0.2::float8)::numeric, 15) = 0.3 and (0.1::float8 + 0.2::float8) <> 0.3::float8, 'float8 0.1 + 0.2 is not 0.3 but rounds to it';
  assert to_char(0.1::float8 + 0.2::float8, 'FM0.0000000000') = '0.3000000000', 'to_char of float8';
  assert to_char(1234567.891, 'FM9,999,999.00') = '1,234,567.89' and to_char(0.5, 'FM990.00') = '0.50' and to_char(-12.5, 'S999.9') = ' -12.5', 'to_char numeric patterns';
  assert to_char(12345678, 'FM999,999,999') = '12,345,678' and to_char(1e15::numeric, 'FM999999999999999999') = '1000000000000000', 'to_char integer patterns';
  assert to_char(123.456, '999.99') = ' 123.46' and to_char(1234, '9999') = ' 1234' and to_char(12345, '9999') = ' ####', 'to_char overflow shows hashes';
  assert to_char(5, 'FMRN') = 'V' and to_char(1994, 'FMRN') = 'MCMXCIV', 'roman numerals';
  assert to_number('1,234.50', '9,999.99') = 1234.50 and to_number('-12', 'S99') = -12, 'to_number';
  assert round(pi()::numeric, 10) = 3.1415926536 and round(exp(1)::numeric, 10) = 2.7182818285, 'pi() and exp(1) to 10 places';
  assert round(sqrt(2::float8)::numeric, 12) = 1.414213562373 and round(ln(10::float8)::numeric, 12) = 2.302585092994 and round(log(100::numeric), 5) = 2.00000, 'sqrt/ln/log';
  assert (select count(*) from generate_series(0.1::numeric, 1.0::numeric, 0.1::numeric)) = 10, 'numeric generate_series has no float drift';
  assert sign(-3.2::numeric) = -1 and abs(-3.2::numeric) = 3.2 and (-5)::numeric % 3 = -2, 'sign / abs / mod';
  assert factorial(20)::text = '2432902008176640000', 'factorial';
  assert 16777217::float4 = 16777216::float4 and 16777217::float8 <> 16777216::float8, 'float4 has 24 bits of precision';
  assert 9007199254740993::float8::bigint = 9007199254740992, 'float8 has 53 bits of precision';
  assert (2^53)::bigint + 1 = 9007199254740993, 'bigint is exact where float8 is not';
  assert 5::numeric / 2 = 2.5 and 5 / 2 = 2 and 5 / 2.0 = 2.5 and (-5) / 2 = -2, 'integer division truncates; numeric does not';
  assert (7::numeric)::text = '7' and (7.0::numeric)::text = '7.0' and (7.00::numeric = 7), 'numeric keeps trailing zeros but compares equal';
  assert (select count(distinct x) from (values (7.0::numeric), (7.00), (7)) v (x)) = 1, 'distinct treats 7.0 and 7.00 as one value';
  assert (select count(distinct x::text) from (values (7.0::numeric), (7.00), (7)) v (x)) = 3, 'but their text forms differ';

  -- errors
  begin perform 1 / 0; assert false, 'int division by zero'; exception when division_by_zero then null; end;
  begin perform 1::numeric / 0; assert false, 'numeric division by zero'; exception when division_by_zero then null; end;
  begin perform 1::float8 / 0; assert false, 'float division by zero'; exception when division_by_zero then null; end;
  begin perform sqrt(-1::numeric); assert false, 'sqrt of a negative'; exception when invalid_argument_for_power_function then null; end;
  begin perform ln(0::numeric); assert false, 'ln(0)'; exception when invalid_argument_for_logarithm then null; end;
  begin perform 99999::numeric(5, 2); assert false, 'numeric(5,2) overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform 999.995::numeric(5, 2); assert false, 'rounding up to 1000.00 overflows numeric(5,2)'; exception when numeric_value_out_of_range then null; end;
  begin perform 'abc'::numeric; assert false, 'bad numeric text'; exception when invalid_text_representation then null; end;
  begin perform 'Infinity'::numeric::int; assert false, 'Infinity::int'; exception when feature_not_supported or numeric_value_out_of_range then null; end;
  begin perform 'NaN'::numeric::bigint; assert false, 'NaN::bigint'; exception when feature_not_supported or numeric_value_out_of_range then null; end;
  begin perform numeric '1e500000'; assert false, 'exponent out of range'; exception when numeric_value_out_of_range or invalid_text_representation then null; end;
end $$;

-- Integer overflow, bit strings, bytea
do $$
begin
  begin perform 2147483647::int + 1; assert false, 'int4 + overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform (-2147483648)::int - 1; assert false, 'int4 - overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform 2147483647::int * 2; assert false, 'int4 * overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform 9223372036854775807::bigint + 1; assert false, 'int8 + overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform 4611686018427387904::bigint * 2; assert false, 'int8 * overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform 40000::int2; assert false, 'int2 cast overflow'; exception when numeric_value_out_of_range then null; end;
  begin perform 3000000000::bigint::int; assert false, 'bigint to int'; exception when numeric_value_out_of_range then null; end;
  begin perform abs((-2147483648)::int); assert false, 'abs(int4 min)'; exception when numeric_value_out_of_range then null; end;
  begin perform (-9223372036854775808)::bigint / -1; assert false, 'int8 min / -1'; exception when numeric_value_out_of_range then null; end;
  begin perform 'x'::int; assert false, 'bad integer text'; exception when invalid_text_representation then null; end;
  begin perform 2147483648::int; assert false, 'literal does not fit in int4'; exception when numeric_value_out_of_range then null; end;
  begin perform 1e20::float8::bigint; assert false, 'float to bigint overflow'; exception when numeric_value_out_of_range then null; end;
  assert 2147483647::int + 1::bigint = 2147483648, 'widening to bigint avoids the overflow';
  assert (select sum(x) from (values (2147483647), (2147483647)) v (x)) = 4294967294, 'sum(int4) accumulates in bigint';
  assert (select sum(x)::text from (values (9223372036854775807::bigint), (9223372036854775807::bigint)) v (x)) = '18446744073709551614', 'sum(bigint) is numeric';
  assert (-2147483648)::int = -2147483647 - 1 and (9223372036854775807)::bigint = 9223372036854775807, 'type limits are representable';
  assert (7 | 8) = 15 and (6 & 3) = 2 and (5 # 1) = 4 and (~0) = -1 and (1 << 10) = 1024 and (-8 >> 1) = -4, 'integer bit operators';
  assert (1::int << 31) = -2147483648, 'shifting into the sign bit is not an error';
  assert 255::int2::text = '255' and (32767::int2)::int = 32767, 'int2 limits';

  -- bit strings
  assert (B'1010' & B'0110')::text = '0010' and (B'1010' | B'0110')::text = '1110' and (B'1010' # B'0110')::text = '1100' and (~ B'1010')::text = '0101', 'bit and/or/xor/not';
  assert (B'1011' << 1)::text = '0110' and (B'1011' >> 1)::text = '0101', 'bit shifts keep the length';
  assert B'101'::int = 5 and 5::bit(8)::text = '00000101' and 5::bit(3)::text = '101' and 13::bit(3)::text = '101', 'int <-> bit casts truncate on the left';
  assert length(B'10101') = 5 and bit_length(B'10101') = 5 and bit_count(B'10101') = 3, 'bit length and bit_count';
  assert get_bit(B'10101', 0) = 1 and get_bit(B'10101', 1) = 0 and set_bit(B'10101', 1, 1)::text = '11101', 'get_bit/set_bit on bit strings (bit 0 is the leftmost)';
  assert (B'101' || B'01')::text = '10101' and substring(B'110101' from 2 for 3)::text = '101' and position(B'01' in B'110101') = 3, 'bit string concat/substring/position';
  assert (B'1' = B'01') is false and B'01' < B'1' and B'10' > B'01', 'bit strings compare as strings of bits';
  begin perform B'102'; assert false, 'invalid bit digit'; exception when invalid_text_representation then null; end;
  begin perform B'101' & B'11'; assert false, 'bit operators need equal lengths'; exception when string_data_length_mismatch then null; end;

  -- bytea
  assert '\xdeadbeef'::bytea::text = '\xdeadbeef', 'bytea hex output';
  assert encode('\xdeadbeef', 'hex') = 'deadbeef' and decode('DEADBEEF', 'hex') = '\xdeadbeef', 'hex encode/decode (decode accepts upper case)';
  assert encode('\x00ff10', 'base64') = 'AP8Q' and decode('AP8Q', 'base64') = '\x00ff10', 'base64';
  assert encode('\x6162ff00', 'escape') = 'ab\377\000' and decode('ab\377\000', 'escape') = '\x6162ff00', 'escape';
  assert encode('hello', 'base64') = 'aGVsbG8=' and encode('hello'::bytea, 'hex') = '68656c6c6f', 'text as bytea';
  assert length('\x00010203'::bytea) = 4 and octet_length('\x'::bytea) = 0, 'bytea length';
  assert ('\x0102'::bytea || '\x03'::bytea) = '\x010203' and substring('\x01020304'::bytea from 2 for 2) = '\x0203', 'bytea concat/substring';
  assert overlay('\x01020304'::bytea placing '\xffff' from 2 for 2) = '\x01ffff04', 'bytea overlay';
  assert position('\x0304'::bytea in '\x01020304') = 3, 'bytea position';
  assert get_byte('\xdeadbeef', 0) = 222 and get_byte('\xdeadbeef', 3) = 239 and set_byte('\xdeadbeef', 1, 0) = '\xde00beef', 'get_byte/set_byte';
  assert get_bit('\x01'::bytea, 0) = 1 and get_bit('\x80'::bytea, 7) = 1 and set_bit('\x00'::bytea, 7, 1) = '\x80'::bytea, 'bytea get_bit/set_bit: bit 0 is the least significant';
  assert bit_count('\xff00ff'::bytea) = 16, 'bit_count on bytea';
  assert md5('abc'::bytea) = '900150983cd24fb0d6963f7d28e17f72' and encode(sha256('abc'::bytea), 'hex') = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', 'md5 and sha256 of "abc"';
  assert encode(sha224('abc'), 'hex') = '23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7' and encode(sha512('abc'), 'hex') like 'ddaf35a193617aba%', 'sha224/sha512';
  assert convert_to('é', 'UTF8') = '\xc3a9' and convert_from('\xc3a9', 'UTF8') = 'é' and convert_to('é', 'LATIN1') = '\xe9', 'convert_to/convert_from';
  assert '\x01' < '\x0100' and '\x0100' < '\x02' and '\xff' > '\x00ff', 'bytea compares bytewise, then by length';
  assert (select array_agg(b order by b) from (values ('\x02'::bytea), ('\x01'), ('\x0100'), ('\x')) v (b))::text = '{"\\x","\\x01","\\x0100","\\x02"}', 'bytea sort order';
  assert reverse('abc') = 'cba' and ('\xdeadbeef'::bytea = '\xDEADBEEF'::bytea), 'reverse(text) and case-insensitive hex input';
  assert ltrim('\x000001'::bytea::text, '\x0') <> '', 'bytea::text keeps the \x prefix';
  assert btrim('\x00010100'::bytea, '\x00'::bytea) = '\x0101', 'bytea btrim';
  assert length(gen_random_uuid()::text) = 36, 'gen_random_uuid is available without an extension';
  begin perform decode('xyz', 'hex'); assert false, 'bad hex'; exception when invalid_parameter_value then null; end;
  begin perform '\xabc'::bytea; assert false, 'odd-length hex'; exception when invalid_parameter_value then null; end;
  begin perform get_byte('\x01', 5); assert false, 'get_byte out of range'; exception when array_subscript_error then null; end;
end $$;

rollback;
