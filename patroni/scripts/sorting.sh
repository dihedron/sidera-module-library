# Prints the databases of the running server whose order of text depends on the
# system: neither PostgreSQL's builtin provider, nor the locale C. Before
# version 15 there is no datlocprovider, and every database takes the C
# library's.
psql -XAtc "
select datname from pg_database
where coalesce(to_jsonb(pg_database)->>'datlocprovider', 'c') <> 'b'
  and not (coalesce(to_jsonb(pg_database)->>'datlocprovider', 'c') = 'c'
           and datcollate in ('C', 'POSIX') and datctype in ('C', 'POSIX'))
order by 1"
