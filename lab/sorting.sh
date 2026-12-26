# Prints a hash of the texts of the table sorting in the order of its index,
# and fails if an index of the database is damaged or out of order. $1 is
# "make" on the leader: it makes the table first, once.
[ "${1:-}" != make ] || psql -XqAt -v ON_ERROR_STOP=1 <<'SQL'
set client_min_messages = warning;
create extension if not exists amcheck;
create table if not exists sorting (t text primary key);
insert into sorting
select w || s || n
from unnest(array['a', 'A', 'b', 'B', 'é', 'É', 'e', 'E', 'z', 'Z', 'ß', 'ss', 'ø', 'o', 'ñ', 'n', 'æ', 'Æ', '中', '😀']) w,
     unnest(array['', '-', ' ', '_', '''']) s, generate_series(1, 50) n
on conflict do nothing;
SQL
psql -XqAt -v ON_ERROR_STOP=1 <<'SQL'
set enable_seqscan = off;
set enable_sort = off;
select count(*) || ' ' || md5(string_agg(t, '|')) from (select t from sorting order by t) s;
set enable_seqscan = on;
set enable_sort = on;
set enable_indexscan = off;
set enable_indexonlyscan = off;
set enable_bitmapscan = off;
select count(*) || ' ' || md5(string_agg(t, '|')) from (select t from sorting order by t) s;
select count(bt_index_check(c.oid, true)) > 0 from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am a on a.oid = c.relam
where a.amname = 'btree' and c.relpersistence = 'p' and i.indisready and i.indisvalid;
select datlocprovider::text || ' ' || datlocale from pg_database where datname = current_database();
SQL
