-- core_constraints_sequences populate. Sequences are advanced by real inserts:
--   accounts.id 1..5, orders.id 100..102 (+ explicit 50), ticket_seq 1000..1015
--   step 5, notes.id 1..3.
set search_path to ts_core_constraints_sequences, public, extensions;

-- 'erin' (closed) and 'Erin' (active) coexist thanks to the partial unique index
insert into accounts (handle, status) values ('alice', 'active');
insert into accounts (handle, status) values ('Bob', 'active');
insert into accounts (handle, status) values ('carol', 'suspended');
insert into accounts (handle, status) values ('erin', 'closed');
insert into accounts (handle, status) values ('Erin', 'active');

insert into orders (account_id, qty, unit_price) values (1, 2, 9.99);
insert into orders (account_id, qty, unit_price) values (1, 1, 100.00);
insert into orders (account_id, qty, unit_price) values (2, 3, 0.50);
-- BY DEFAULT identity accepts an explicit id (it does not move the sequence)
insert into orders (id, account_id, qty, unit_price) values (50, 3, 1, 1.00);

insert into notes (order_id, body) values (100, 'first');
insert into notes (order_id, body) values (101, 'second');
-- a legacy row that violates the NOT VALID constraint added right after it
insert into notes (order_id, body) values (102, 'this legacy note is far too long');
alter table notes add constraint notes_body_len_chk check (length(body) <= 10) not valid;

-- deferred FK: child before parent inside one transaction
begin;
insert into nodes values (2, 1);
insert into nodes values (1, null);
insert into nodes values (3, 2);
commit;

insert into bookings values (1, 1, '[10,20)');
insert into bookings values (2, 1, '[20,30)');
insert into bookings values (3, 2, '[10,20)');
