# poDB

poDB is a database-independent SQL interface for Oberon-2, written for
**poc**, the Peaseblossom Oberon Compiler. A program is written once against
module `Db`. It can start out on SQLite and move to PostgreSQL by changing
the connection URL and the driver it imports.

- `Db`: connections, prepared statements, parameters bound by number or by
  `:name`, and columns read by number or by name.
- `DbSqlite`: the SQLite driver, on `libsqlite3`.
- `DbPostgres`: the PostgreSQL driver, on `libpq`.
- `DbEmbersql`: the EmberSQL driver, on `libembersql`, which runs Firebird's
  engine inside the program on a database file.
- `DbDuckdb`: the DuckDB driver, on `libduckdb`, a database in a file or in
  memory made for analysing large tables.
- `DbTenonsql`: the TenonSQL driver, on `libtenonsql`, a database in a file
  or in memory with strict types and standard SQL.

The design, and the reasons for it, are in
[`doc/oberon-db-interface.md`](doc/oberon-db-interface.md).

## Requirements

- poc 0.9.0 or later (the Fedora package `peaseblossom`).
- For `DbSqlite`: SQLite 3.37 or later and its development files
  (`sqlite-devel`). The driver uses `sqlite3_changes64`, which 3.37 added.
  SQLite is required: the build stops without it, so that there is always
  at least one driver.
- For `DbPostgres`: libpq 17 or later and its development files
  (`libpq-devel`). The driver uses `PQclosePrepared`, which libpq 17 added.
  Without them the build leaves `DbPostgres` out (see below).
- For `DbEmbersql`: EmberSQL 0.1.0 with `ember_column_null`, added on
  2026-12-25, installed with its `make install`, and Firebird 5, which
  EmberSQL loads. `pkg-config` cannot tell an older 0.1.0 apart: programs
  then fail to link or to start, with that name undefined. Without EmberSQL the build leaves
  `DbEmbersql` out.
- For `DbDuckdb`: DuckDB 2.0 or later (tested with 2.0.1), its header and
  shared library. Without them the build leaves `DbDuckdb` out.
- For `DbTenonsql`: TenonSQL 0.0.1 with `tenon_data_version`, added on
  2027-01-02, installed with its `make install`. `pkg-config` cannot tell an
  older 0.0.1 apart: programs then fail to link or to start, with that name
  undefined. Without TenonSQL the build leaves `DbTenonsql` out.
- For `make check-postgres`: `postgresql-server`, for `initdb` and `pg_ctl`.
  The tests make and run a private cluster of their own, under `build/`.
- For `make check-valgrind`: valgrind.

## Building and installing

```
make                 # the libraries, under -O2 and -OC, with and without -g
make check           # the tests that need no server
make check-postgres  # the PostgreSQL tests, on a throwaway local cluster
make install         # into ~/.local/lib/poc
make uninstall       # remove them from ~/.local/lib/poc
```

`make` builds six poc libraries, each in four variants (`O2`, `O2-g`,
`OC`, `OC-g`) under `build/lib`:

| Library | Modules | Links with |
|---|---|---|
| `db` | `Db`, `DbCStrings` | nothing |
| `db-sqlite` | `DbSqlite` | `-lsqlite3` |
| `db-postgres` | `DbPostgres` | `-lpq` |
| `db-embersql` | `DbEmbersql` | `-lembersql` |
| `db-duckdb` | `DbDuckdb` | `-lduckdb` |
| `db-tenonsql` | `DbTenonsql` | `-ltenonsql` |

`db` and `db-sqlite` are always built, and the build stops if SQLite 3.37 or
later is not found. It asks `pkg-config` for `sqlite3`, or, if `pkg-config`
knows no `sqlite3`, looks for `/usr/include/sqlite3.h`; giving `SQLITE_FLAGS`
(below) skips the test. Each other driver's library is built only if its
database is found; `make` says which it left out, and `make install`
installs only what was built.

For PostgreSQL the build asks `pkg-config` for libpq 17 or later. If it is
not there, `db-postgres` is left out. `make check` then builds its test programs without
`DbPostgres`, and `make check-postgres` reports that it skipped its tests.
`make POSTGRES=no` leaves `db-postgres` out even when libpq is there, and
`make POSTGRES=yes` builds it without asking `pkg-config`.

EmberSQL is treated the same way, with `EMBERSQL=no` and `EMBERSQL=yes`. It
installs itself in `~/.local` by default, where `pkg-config` does not look
unless it is told to:

```
export PKG_CONFIG_PATH=~/.local/lib64/pkgconfig
```

`db-embersql` records the directory EmberSQL was in when it was built, so a
program that uses it needs no `LD_LIBRARY_PATH`. If you move EmberSQL,
build poDB again.

All of this holds for TenonSQL too, with `TENONSQL=no` and `TENONSQL=yes`. It
also installs itself in `~/.local`, so the same `PKG_CONFIG_PATH` finds both.

DuckDB's release archive for Linux, from its
[installation page](https://duckdb.org/docs/2.0/installation.html?environment=c),
has no `.pc` file. Unpack it in a directory that will stay, and name that in
`DUCKDB_DIR`:

```
export DUCKDB_DIR=/opt/duckdb/2.0.1   # holds duckdb.h and libduckdb.so
make
```

Without `DUCKDB_DIR`, or if it does not hold both files, the build asks `pkg-config` for `duckdb`, and without
either it leaves `db-duckdb` out. `DUCKDB=no` leaves it out regardless.
`db-duckdb` records the directory too.

The header and library directories of SQLite and libpq come from
`pkg-config` too (on the BSDs they are under `/usr/local` or `/usr/pkg`);
without `sqlite3.pc` the build links with plain `-lsqlite3`. On NetBSD
each library directory is also made a run path (`-Wl,-R`), since its
run-time linker does not search `/usr/pkg/lib`. `SQLITE_FLAGS`, `PQ_FLAGS`,
`EMBERSQL_FLAGS`, `DUCKDB_FLAGS` and `TENONSQL_FLAGS`, given as poc arguments, override what `pkg-config` says:

```
make PQ_FLAGS='-c-flag -I/opt/pg/include -link -L/opt/pg/lib -link -lpq'
```

`make install` installs them in `$(POCLIBDIR)`, which is
`$(PREFIX)/lib/poc`, and `PREFIX` is `~/.local` by default:

```
make install PREFIX=/opt/podb
```

`make uninstall`, given the same `PREFIX` or `POCLIBDIR`, removes the
files that `make install` put there and leaves any other library's alone.

A library records the poc version that built it, and another poc refuses
it, so `make` rebuilds the libraries after an upgrade of poc. Run
`make install` to install the new ones.

## Using it

Import `Db` and the driver for each database the program may use. Importing
a driver is what registers it, so the import is needed even though the
program never names the driver:

```oberon
MODULE People;
(* Print everyone aged 40 or over. *)

IMPORT Db, Out, DbSqlite;   (* DbSqlite registers the "sqlite" scheme *)

VAR conn: Db.Connection; st: Db.Statement; name: ARRAY 64 OF CHAR;

BEGIN
  IF ~Db.Open("sqlite:people.db", conn) THEN
    Out.String(Db.lastError); Out.Ln; HALT(1)
  END;
  IF conn.Prepare("SELECT id, name FROM person WHERE age >= :min_age ORDER BY id", st) THEN
    st.BindIntByName("min_age", 40);
    WHILE st.Step() DO
      st.ColumnTextByName("name", name);
      Out.Int(st.ColumnIntByName("id"), 0); Out.String("  "); Out.String(name); Out.Ln
    END;
    st.Finalize
  END;
  IF conn.err # Db.noError THEN Out.String(conn.msg); Out.Ln END;
  conn.Close
END People.
```

Build it against the installed libraries. poc finds the libraries a program
needs from the modules it imports, and links each with the C library it
recorded:

```
poc -library-path ~/.local/lib/poc People.Mod
poc -OC -library-path ~/.local/lib/poc People.Mod
```

The program and every library it uses must share one size model: `-O2` (the
default) or `-OC`. Integer values in `Db` are `HUGEINT`, which is 64 bits
under both.

`examples/DbDemo.Mod` is a longer example: it creates a table, inserts rows
in a transaction with named parameters, and selects with a positional one.

### Connection URLs

The part of the URL before the first `:` chooses the driver. For a database
in a file, the rest is the path. An absolute path follows `//`, so its URL
has **three slashes**, as a `file:` URL does:

| Driver | Relative to the current directory | Absolute path | In memory |
|---|---|---|---|
| `DbSqlite` | `sqlite:demo.db` | `sqlite:///abs/file.db` | `sqlite::memory:` |
| `DbEmbersql` | `embersql:demo.fdb` | `embersql:///abs/file.fdb` | none |
| `DbDuckdb` | `duckdb:demo.duckdb` | `duckdb:///abs/file.duckdb` | `duckdb::memory:` |
| `DbTenonsql` | `tenonsql:demo.db` | `tenonsql:///abs/file.db` | `tenonsql::memory:` |

With only two slashes, `abs` in `sqlite://abs/file.db` would be the name of a
host, which these databases do not have, so `Db.Open` fails and
`Db.lastError` says what to write. `DbPostgres` takes libpq's URLs, such as
`postgres://user@host/dbname`; see [its section](#the-postgresql-driver).

### Moving to PostgreSQL

Change the URL, and import `DbPostgres` instead of, or as well as,
`DbSqlite`:

```oberon
IMPORT Db, Out, DbPostgres;
...
  IF ~Db.Open("postgres://user@host/dbname", conn) THEN
```

A program that imports several drivers chooses one at run time from the URL's
scheme. `DbDemo` does this: `DbDemo sqlite::memory:` and `DbDemo
postgres:///dbname` run the same code on each database.

The SQL has to suit both databases, too. The design's section 4 lists what
poDB cannot hide: auto-increment keys, typing, dialect features.

## Conventions

- Parameters are numbered from 1, columns from 0. Binding and reading by
  name avoid the difference.
- SQL uses `?` or `:name` placeholders, not both in one statement. `Db`
  rewrites them for each database.
- `Reset` keeps the values bound to the parameters, so bind again only
  those that change.
- If a bind fails (a misspelled name, an invalid date), `Step` does not run
  the statement: it returns FALSE, with the first failed bind's error in
  `conn.err` and `conn.msg`, even if later binds succeeded. So a check after
  `Step` is enough. To use the statement again, `Reset` it after that
  `Step`; a `Reset` before it does not clear the error.
- Every operation sets `conn.err` and `conn.msg`. `Step` returns FALSE both
  when the rows run out and when it fails, so check `conn.err` after a
  stepping loop.
- `Commit` returns TRUE only if the transaction's changes are saved. On
  PostgreSQL and DuckDB a statement that fails undoes the whole transaction:
  nothing else can run in it, and `Commit` rolls it back and gives `errSql`.
  On SQLite, EmberSQL and TenonSQL only the failed statement is undone. SQL of your
  own, `conn.Exec("COMMIT")`, does not have this check.
- `Finalize` every statement and `Close` every connection. The collector
  frees the Oberon records, but not the database's handles.
- `ColumnText` truncates a value to fit the buffer, and always ends it with
  `0X`. `ColumnBlob` truncates too, adds no `0X`, and returns the value's
  whole length.
- `Changes` gives the number of rows a prepared statement's last run
  inserted, updated or deleted, once `Step` has returned FALSE.
  `conn.Changes()` gives the count of the last statement to finish, so after
  `conn.Exec(...)` it is the rows `Exec` changed. `Exec` runs its statement
  to the end, so an `UPDATE ... RETURNING` is counted whole.
- `conn.DataVersion(v)` sets `v` to a number that changes when another
  connection, in the same program or another, has committed a change. A
  program that keeps what it has read can ask it now and then to know when to
  read again. The program's own changes on `conn` do not count. Ask outside a
  transaction, since the number stays in one that has read something. Only
  SQLite and TenonSQL can tell: with the other drivers it returns FALSE, and
  `conn.err` is `errUnsupported`.
- For binary data, declare the column `BYTEA`, bind with `BindBlob` and read
  with `ColumnBlob`. SQLite accepts the type name and stores the bytes
  unchanged.
- For booleans, declare the column `BOOLEAN`, bind with `BindBool` and read
  with `ColumnBool`. Both databases see 1 or 0.
- For dates and times, declare the column `DATE` or `TIMESTAMP` (not
  `TIMESTAMPTZ`), bind a `Db.DateTime` with `BindDate` or `BindDateTime`,
  and read it with `ColumnDateTime`. Values travel as ISO 8601 text
  (`2026-10-28 14:30:05`), which SQLite stores as it is and which sorts in
  date order. `DateTime` has no time zone, so keep the values in UTC. The
  PostgreSQL driver puts its session in UTC, so a `TIMESTAMPTZ` column
  works too: it reads in UTC, and a bound time stamp is taken as UTC.
  An invalid date, such as February 30, sets `errRange`.
- For a large result, prepare the query with `conn.PrepareQuery(sql, rows,
  st)` instead of `conn.Prepare(sql, st)`. The database then reads its rows
  `rows` at a time, other statements can run while it is stepped, and
  stopping early costs nothing. Step it only between `conn.Begin()` and
  `conn.Commit()` (or `Rollback()`). On PostgreSQL its rows come from a
  cursor, which the end of the transaction closes.

## The SQLite driver

**URLs.** `Db.Open` takes:

| URL | Database |
|---|---|
| `sqlite:demo.db` | the file `demo.db`, relative to the current directory |
| `sqlite:///abs/file.db` | the file `/abs/file.db` |
| `sqlite::memory:` or `sqlite:///:memory:` | a new in-memory database |

The file is created if it does not exist.

**Types.** A value reads as SQLite stored it: `INTEGER` as `typeInt`, `REAL`
as `typeReal`, `TEXT` as `typeText`, a BLOB as `typeBlob`, NULL as
`typeNull`. `ColumnInt`,
`ColumnReal` and `ColumnText` convert any value as SQLite does, without an
error: `ColumnInt` of the text `'abc'` is 0, and of `2.7` is 2.

**Limits.**

- `ColumnText` of a BLOB gives its bytes up to the first `0X`. Use
  `ColumnBlob`.
- `Prepare` takes one SQL statement. Text after the first statement's end is
  an error, as on PostgreSQL.

## The PostgreSQL driver

**URLs.** The schemes `postgres` and `postgresql` both select the driver,
which hands the whole URL to libpq's `PQconnectdb`. Anything libpq accepts
in a URI works, including the environment variables it reads (`PGHOST`,
`PGUSER`, `PGPASSWORD` and so on):

| URL | Connects to |
|---|---|
| `postgres://user:pw@host:5432/dbname` | `dbname` on `host` over TCP |
| `postgres:///dbname` | `dbname` on the default local socket |
| `postgres:///dbname?host=/path/to/socket/dir` | `dbname` on a socket in that directory |

Avoid a password in a URL written into a program. Use `~/.pgpass` or
`PGPASSWORD` instead.

**Types.** Values travel as text both ways. Numbers are formatted as text to
bind them and parsed from text to read them. A column's type comes from the
type the server declares for it:

| PostgreSQL type | `ColumnType` |
|---|---|
| `smallint`, `integer`, `bigint` | `typeInt` |
| `boolean` | `typeInt`, reading as 1 or 0 |
| `real`, `double precision`, `numeric` | `typeReal` |
| `bytea` | `typeBlob` |
| NULL, any type | `typeNull` |
| anything else | `typeText` |

`ColumnInt` truncates a real value toward zero, as SQLite does. Unlike
SQLite, `ColumnInt` or `ColumnReal` of text that is not a number gives 0
with `conn.err` set to `errRange`.

**Limits.**

- The driver sets `DateStyle` to `ISO` and `TimeZone` to `UTC` when it
  connects, so the session's SQL works in UTC: `now()` displays in UTC,
  and `date_trunc('day', ...)` of a `timestamptz` cuts days at UTC
  midnight. After a `SET TimeZone` of its own, a program's `timestamptz`
  values read with an offset (`+02`) that `ColumnDateTime` rejects with
  `errRange`.
- `ColumnText` of a `bytea` gives PostgreSQL's hex form (`\x...`). Use
  `ColumnBlob`.
- `BindBlob` sends its bytes in binary format, so its parameter should be a
  `bytea`.
- A `numeric` reads as `typeReal`, so `ColumnReal` loses digits beyond a
  `LONGREAL`'s. Read it with `ColumnText` to keep them all.
- A query's rows arrive in chunks of 100, and `Step` holds one chunk at a
  time. But while they arrive the connection can do nothing else, so a
  statement run inside a loop over another's rows makes the driver read
  the rest of the outer result into memory. For a very large result, use
  `PrepareQuery`, or run the inner statements on a second connection.
- `Reset` or `Finalize` partway through a `Prepare`d statement's result
  reads and discards the rest of it. A `PrepareQuery` statement's are
  free.
- `PrepareQuery` takes only a query, a `SELECT` or `VALUES`: an
  `INSERT ... RETURNING` fails when it is prepared. Stepped outside a
  transaction it fails with `errSql`. After the transaction ends, it gives
  the rest of the batch it holds, then fails.
- A query that fails partway gives the rows before the error, then the
  error, as on SQLite.
- The server's notices, such as `DROP TABLE IF EXISTS`'s "skipping", are
  discarded.
- Operators containing `?` (some of JSONB's, such as `?|`) confuse the
  placeholder translation. Avoid them in SQL given to `Db`, or use the
  equivalent functions (`jsonb_exists_any`).

## The EmberSQL driver

EmberSQL is a database in a file, as SQLite is, but with Firebird's strict
types and Firebird's SQL. It does not connect to a Firebird server.

**URLs.** `Db.Open` takes:

| URL | Database |
|---|---|
| `embersql:demo.fdb` | the file `demo.fdb`, relative to the current directory |
| `embersql:///abs/file.fdb` | the file `/abs/file.fdb` |

The file is created if it does not exist. There are no in-memory databases, and a path cannot contain
a colon.

**SQL.** Moving a program here from SQLite takes more changes to its SQL than
moving it to PostgreSQL does. `DbDemo`, for one, does not run on EmberSQL,
because of its `CREATE TABLE IF NOT EXISTS` and `TEXT`. EmberSQL's
`docs/sql.md` has the whole list; these come up first:

| Instead of | Write |
|---|---|
| `TEXT` | `VARCHAR(n)`, or `BLOB SUB_TYPE TEXT` for long text |
| `BYTEA` | `BLOB` |
| `SELECT 1` | `SELECT 1 FROM rdb$database` |
| `VALUES (1), (2)` | an `INSERT` for each |
| `LIMIT 10` | `FETCH FIRST 10 ROWS ONLY` (PostgreSQL takes this too) |
| `CREATE TABLE IF NOT EXISTS` | look the table up in `rdb$relations` first |

**Column names.** A name without double quotes is in upper case: `SELECT id`
gives a column called `ID`. Reading by name ignores case, so
`ColumnIntByName("id")` finds it. For a program that prints the names,
`SELECT id AS "id"` gives `id`, on every database. Quoting the name in
`CREATE TABLE` keeps its case too, but then every statement must quote it.

**Types.**

| EmberSQL type | `ColumnType` |
|---|---|
| `SMALLINT`, `INTEGER`, `BIGINT`, `INT128` | `typeInt` |
| `BOOLEAN` | `typeInt`, reading as 1 or 0 |
| `FLOAT`, `DOUBLE PRECISION`, `NUMERIC`, `DECIMAL`, `DECFLOAT` | `typeReal` |
| `BLOB`, `BINARY`, `VARBINARY` | `typeBlob` |
| NULL, any type | `typeNull` |
| anything else | `typeText` |

A bound value is never rounded or cut short. If the parameter's type cannot
hold it exactly, the bind fails with `errRange`: 40000 for a `SMALLINT`,
12.125 for a `NUMERIC(9,2)`, 11 characters for a `VARCHAR(10)`. A value of
the wrong type, such as `'x'` for an `INTEGER`, fails with `errSql`, when it
is bound rather than in `Step`. Either way `Step` reports it too.

**Limits.**

- **Time stamps hold multiples of 100 microseconds.** Binding a `DateTime`
  with any other `microsecond` fails with `errRange`.
- `ColumnDateTime` gives a `TIMESTAMP WITH TIME ZONE` in UTC, and a bound time
  stamp without a zone is taken as UTC. `ColumnText` gives it as stored, with
  its zone: `2026-10-28 14:30:05.0000 Europe/Paris`.
- **Statements outside a transaction are slow**, `SELECT` included, because
  each has a transaction of its own, which Firebird writes to the disk. On
  the machine it was tested on, 300 runs of a prepared `SELECT` took 12
  seconds, and 0.1 seconds inside one transaction. Put `Begin` and `Commit` around
  a group of them. For many separate `SELECT`s, start the transaction with
  `conn.Exec("BEGIN READ ONLY READ COMMITTED")`: each still sees what other
  connections have committed. `Commit` when there is a pause, since until
  then no other connection can drop a table it has read, and old versions of
  rows are kept.
- A table or column made in a transaction can be used only after `Commit`.
- `Commit` fails with `errSql` while a statement still has rows to give.
  `Reset` or `Finalize` it first.
- A table cannot be dropped while any statement that uses it is prepared.
- `:a` and `:A` are the same parameter, under the name written first.
- `ColumnText` of a `BLOB` gives hexadecimal. Use `ColumnBlob`.
- `Close` finalizes the statements that are still open, so they cannot be
  used after it.
- EmberSQL's own limits apply: one user at a time per file, no use after
  `fork`, and not in a program that also loads Firebird's client library.

## The DuckDB driver

**URLs.** They have the same forms as SQLite's:

| URL | Database |
|---|---|
| `duckdb:demo.duckdb` | the file `demo.duckdb`, relative to the current directory |
| `duckdb:///abs/file.duckdb` | the file `/abs/file.duckdb` |
| `duckdb::memory:` or `duckdb:///:memory:` | a new in-memory database |

The file is created if it does not exist.

**SQL.** DuckDB follows PostgreSQL's dialect, and takes much of SQLite's too.
`DbDemo` runs on it with no change but the import.

**Types.**

| DuckDB type | `ColumnType` |
|---|---|
| the integer types, `HUGEINT` included | `typeInt` |
| `BOOLEAN` | `typeInt`, reading as 1 or 0 |
| `FLOAT`, `DOUBLE`, `DECIMAL` | `typeReal` |
| `BLOB` | `typeBlob` |
| NULL, any type | `typeNull` |
| anything else | `typeText` |

DuckDB converts a bound value to the type it needs when the statement runs.
Text that does not suit the type then makes `Step` fail with `errSql`, but a
number with too many decimal places is **rounded**: 2.5 bound to an `INTEGER`
is stored as 3.

**Limits.**

- **One process at a time** can have a file open. Another gets an error from
  `Db.Open`. Connections within one program share the file.
- **A result is held in memory** until its last row, `Reset` or `Finalize`,
  also with `PrepareQuery`. DuckDB can stream a result, but then nothing else
  can run on the connection.
- Reading a list, struct, map or other nested value gives `errSql`. Convert
  it in the SQL: `CAST(tags AS VARCHAR)`.
- `7 / 2` is 3.5, and `1 / 0` is `inf`. Use `//` for whole numbers.
- `INTEGER PRIMARY KEY` does not number rows by itself. Use a sequence.
- The driver sets the session's `TimeZone` to `UTC`, so `ColumnDateTime`
  reads a `TIMESTAMPTZ` in UTC and a bound time stamp is taken as UTC.
- DuckDB downloads an extension by itself when the SQL needs one that is not
  built in. `SET autoinstall_known_extensions = false` stops that.
- DuckDB uses threads of its own, one for each processor. `SET threads = 2`
  limits them.

## The TenonSQL driver

TenonSQL is a database in a file, as SQLite is, but with strict types and
standard SQL. SQLite does the storing inside it, but the two cannot share a
file: `tenonsql-import`, which comes with TenonSQL, makes a TenonSQL database
from a SQLite one.

**URLs.** They have the same forms as SQLite's:

| URL | Database |
|---|---|
| `tenonsql:demo.db` | the file `demo.db`, relative to the current directory |
| `tenonsql:///abs/file.db` | the file `/abs/file.db` |
| `tenonsql::memory:` or `tenonsql:///:memory:` | a new in-memory database |

The file is created if it does not exist.

**SQL.** `DbDemo` runs on it with no change but the import. TenonSQL's
`docs/sql.md` describes its SQL, and lists what differs from SQLite's.
These come up first:

| Instead of | Write |
|---|---|
| `BYTEA` | `BLOB` |
| `id = '1'`, for an `INTEGER` | `id = 1`: only like is compared with like |
| `d = '2026-10-28'`, for a `DATE` | `d = DATE '2026-10-28'`, or a parameter |
| `? IS NULL` | `CAST(? AS INTEGER) IS NULL`: something must give a parameter its type |
| `:a` for an `INTEGER` and a `BIGINT` in one statement | two names, or a `CAST`: a name has one type |
| an `INTEGER PRIMARY KEY` that numbers rows by itself | `INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY` |

**Types.**

| TenonSQL type | `ColumnType` |
|---|---|
| `SMALLINT`, `INTEGER`, `BIGINT` | `typeInt` |
| `BOOLEAN` | `typeInt`, reading as 1 or 0 |
| `REAL`, `FLOAT`, `DOUBLE PRECISION`, `NUMERIC`, `DECIMAL` | `typeReal` |
| `BLOB`, `VARBINARY` | `typeBlob` |
| NULL, any type | `typeNull` |
| anything else | `typeText` |

A distinct type (`CREATE TYPE`) counts as the type it is made from.

A bound value is never rounded or cut short. If the parameter's type cannot
hold it exactly, the bind fails with `errRange`: 40000 for a `SMALLINT`,
12.125 for a `NUMERIC(9,2)`, 11 characters for a `VARCHAR(10)`. A value of
the wrong type, such as `'x'` for an `INTEGER`, fails with `errSql`, when it
is bound rather than in `Step`. Either way `Step` reports it too.

**Limits.**

- A `LONGREAL` bound to a `NUMERIC` is the shortest decimal number that reads
  back as the same `LONGREAL`, so 12.1 is 12.1. To give a `NUMERIC` more than
  15 digits, bind them as text with `BindText`, with an exponent or without.
- **`BindReal` to a `REAL` column** takes only what a `REAL` can hold: 0.5, or
  an Oberon `REAL`, but not `0.1D0`, which gives `errRange`. Declare the
  column `DOUBLE PRECISION` to store any `LONGREAL`.
- The driver sets the session's time zone to UTC, so `CURRENT_DATE` and
  `LOCALTIMESTAMP` are in UTC too. `ColumnDateTime` gives a `TIMESTAMP WITH
  TIME ZONE` in UTC, and a bound time stamp without an offset is taken as
  UTC, whatever zone the program sets later.
- `ColumnDateTime` of a `TIME` gives `errRange`. Read it with `ColumnText`.
- **One connection writes at a time.** A write waits up to 5 seconds for
  another to finish, then fails with `errSql`. In a transaction that has read
  something before its first write, the write fails at once if another
  connection has written since: `Rollback` and do it all again, or start with
  `conn.Exec("START TRANSACTION READ WRITE")` instead of `Begin`.
- An error such as a full disk can undo the whole transaction. `Commit` then
  rolls back and gives `errSql`. Whenever `Commit` returns FALSE the
  transaction is over.
- A statement outside a transaction that changes something waits for the
  disk. Put many of them between `Begin` and `Commit`.
- `:a` and `:A` are the same parameter, under the name written first.
- An expression without an `AS` has the column name `""`.
- `ColumnText` of a `BLOB` gives hexadecimal. Use `ColumnBlob`.
- `Close` finalizes the statements that are still open, so they cannot be
  used after it.
- TenonSQL has had no release yet, and until then the format of its files can
  change.

## License

poDB is under the BSD 3-Clause License, as Peaseblossom is. See
[`LICENSE`](LICENSE).
