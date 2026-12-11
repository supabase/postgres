-- ext_address_standardizer setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists address_standardizer schema extensions;
create extension if not exists address_standardizer_data_us schema extensions;
