-- ext_postgis_topology setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists postgis schema extensions;
create extension if not exists postgis_topology;
