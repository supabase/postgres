-- This is a very basic test because you can't get the value returned
-- by a pg_net request in the same transaction that created it;

set role postgres;
create extension pg_net;
reset role;

select
  net.http_get (
    'https://postman-echo.com/get?foo1=bar1&foo2=bar2'
  ) as request_id;
drop extension pg_net;
