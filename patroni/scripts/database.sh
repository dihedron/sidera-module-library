# check: the role $1 logs in to its database at $2, over TLS, with the password
# in PW. apply: make the role and the database if they are missing, and set the
# password, which psql reads from its environment.
check() {
	PGPASSWORD="$PW" psql "host=$2 user=$1 dbname=$1 sslmode=verify-full sslrootcert=/etc/patroni/tls/ca.crt" -XAtc 'select 1' >/dev/null 2>&1
}

apply() {
	psql -XqAt -v ON_ERROR_STOP=1 -v name="$1" <<'SQL'
\set pw `printf %s "$PW"`
select format('create role %I login', :'name') where not exists (select from pg_roles where rolname = :'name') \gexec
alter role :"name" password :'pw';
select format('create database %I owner %I', :'name', :'name') where not exists (select from pg_database where datname = :'name') \gexec
SQL
}
