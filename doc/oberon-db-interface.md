# A Database-Independent SQL Interface for Peaseblossom Oberon (poc)

**Goal:** write application code once against a single interface, start development on SQLite, and move to PostgreSQL later by changing little more than the connection URL.

**Status:** implemented. `Db`, `DbSqlite` and `DbPostgres` are built with poc 0.9.0 under both of its size models and tested against SQLite and PostgreSQL. A third driver, `DbEmbersql`, was added on 2026-12-25, and a fourth, `DbDuckdb`. A fifth, `DbTenonsql`, was added on 2027-01-01. The working code is in `src/`, `examples/` and `test/`, and the repository's `README.md` says how to build and use it. `Db.Mod` and `DbDemo.Mod` in this directory are kept as they were first written, before poc was available, apart from a note at the top of each that points to its working copy. [Section 6](#6-state-of-the-implementation) says where the working copies differ from them, and records the decisions made while implementing the design.

---

## 1. Background: what already exists

A search for existing Oberon-2 SQL bindings found only older or niche work, and nothing for SQLite, PostgreSQL or MySQL:

| Item | What it is | Relevance |
|---|---|---|
| Steindl, *Accessing ODBC Databases from Oberon Programs* (JKU Linz, 1996) | Modules `SQL`, `SQLExt` and `ESQL` for ODBC access from Oberon V4 on Windows | Historical precedent; ODBC is a possible route to many databases. Code availability unconfirmed. |
| `libpobj` in OOC (Optimizing Oberon-2 Compiler) | Persistent-object library; the PObjects Java project says it is a port of it and ties into SQL | Possibly useful as a design reference; supported databases unverified. |
| Knasmüller, Oberon-2 binding for ODMG-93 (JKU, 1998) | Binding for object-oriented databases, with OQL | Object database, not SQL; only loosely relevant. |

The repository for poc (`tkurtbond/peaseblossom`) describes an Oberon-2 compiler with an LLVM backend for Linux and the BSDs, plus a separate VAX/VMS backend. Its README says the User's Guide covers calling C and the runtime modules. It mentions no database support, so a binding has to be built on its C-calling facility.

## 2. Design

The design has three layers.

1. **`Db`**: abstract types and a driver registry. Application code imports only this (plus the driver modules it wants linked in).
2. **Drivers** (`DbSqlite`, `DbPostgres`, `DbEmbersql`, `DbDuckdb`, `DbTenonsql`): each extends the abstract types, overrides the abstract procedures, and registers itself under a URL scheme from its module body.
3. **Native client libraries**: `libsqlite3`, `libpq`, `libembersql`, `libduckdb` and `libtenonsql`, reached through poc's C-call mechanism.

### 2.1 Connection URLs

```
sqlite:relative/file.db
sqlite:///path/to/file.db
sqlite::memory:
sqlite:///:memory:
postgres://user:pw@host:5432/dbname
postgresql:///dbname?host=/path/to/socket/dir
embersql:relative/file.fdb
embersql:///path/to/file.fdb
duckdb:relative/file.duckdb
duckdb:///path/to/file.duckdb
duckdb::memory:
tenonsql:relative/file.db
tenonsql:///path/to/file.db
tenonsql::memory:
```

`Db.Open(url, conn)` reads the scheme before the first `:`, finds the registered driver, and hands the full URL to that driver's `Open`.

For a database in a file, an absolute path follows `//` and an empty host, so its URL has three slashes: `duckdb:///path/to/file.duckdb` is the file `/path/to/file.duckdb`. With two, the first part of the path would be a host, and `Open` refuses it.

Oberon-2 has no dynamic loading, so a driver is only available if its module is imported (and therefore linked). Switching databases means changing the URL and the import line. If both drivers are imported, the URL alone decides at runtime.

### 2.2 Abstract types

Oberon-2 has no interfaces, so abstraction is done with type-bound procedures on record types and type extension.

- `Driver`: `Open(url): Connection`
- `Connection`: `Close`, `Prepare`, `Changes`, `DataVersion`, plus `Exec`, `Begin`, `Commit`, `Rollback`
- `Statement`: parameter binding, stepping, and column access

`Exec`, `Begin`, `Commit` and `Rollback` are written once in `Db`, on top of `Prepare` and `Step` (the latter three issue the SQL `BEGIN`, `COMMIT` and `ROLLBACK`). A driver therefore only has to implement `Open`, `Close`, `Prepare`, `Changes` and the `Statement` methods. `DataVersion` is optional: `Db`'s own fails with `errUnsupported`. The procedures for booleans, dates and times (section 2.9) are written once in `Db` too, on top of the integer and text procedures.

### 2.3 API summary

| Procedure | Purpose |
|---|---|
| `Db.Open(url, VAR conn): BOOLEAN` | Open a connection; on failure sets `Db.lastError` |
| `Db.Register(driver, scheme)` | Called by a driver at module initialisation |
| `conn.Close` | Close the connection |
| `conn.Prepare(sql, VAR stmt): BOOLEAN` | Prepare a statement |
| `conn.PrepareQuery(sql, rows, VAR stmt): BOOLEAN` | Prepare a query whose rows the database reads `rows` at a time, to be stepped inside a transaction (section 2.10); `rows` < 1 sets `errRange` |
| `conn.Exec(sql): BOOLEAN` | Run a parameterless statement to its end, ignoring any result rows |
| `conn.Changes(): HUGEINT` | Rows inserted, updated or deleted by the last statement whose `Step` returned FALSE at the end of its run, `Exec`'s included; 0 if that run failed |
| `conn.DataVersion(VAR v): BOOLEAN` | Set `v` to a number that changes when another connection has committed a change; FALSE with `errUnsupported` if the database cannot tell (section 2.11) |
| `conn.Begin() / Commit() / Rollback()` | Transactions |
| `stmt.BindNull(i)` / `BindInt(i, v)` / `BindReal(i, v)` / `BindText(i, v)` | Bind parameters by number (1-based) |
| `stmt.BindBlob(i, VAR v, n)` | Bind the `n` bytes `v[0]` … `v[n-1]`, which may include `0X`, as a BLOB (`bytea` on PostgreSQL); `n` outside `0` … `LEN(v)` sets `errRange` |
| `stmt.BindNullByName(n)` / `BindIntByName(n, v)` / `BindRealByName(n, v)` / `BindTextByName(n, v)` / `BindBlobByName(n, VAR v, len)` | Bind parameters by name (no colon); unknown name sets `conn.err` to `errRange`, and `Step` then refuses to run (section 2.4) |
| `stmt.ParamIndex(name): INTEGER` | 1-based number for a parameter name, or 0 |
| `Db.Translate(sql, prefix, VAR out, VAR params): BOOLEAN` | Used by drivers: rewrites placeholders to `?1…` or `$1…` and records names |
| `Db.SetBindError(s, code, msg)` / `Db.BindFailed(s): BOOLEAN` / `Db.ResetBindError(s)` | Used by drivers: remember a failed bind, report it in `Step`, forget it in `Reset` (section 2.4) |
| `stmt.Step(): BOOLEAN` | Advance; TRUE if a row is available; FALSE, running nothing, if a bind failed |
| `stmt.Reset` / `stmt.Finalize` | Rewind, keeping the parameters' values, or release the statement |
| `stmt.Changes(): HUGEINT` | Rows the last run inserted, updated or deleted, once `Step` has returned FALSE; 0 before then, after `Reset`, and for any other statement |
| `stmt.ColumnCount()` / `ColumnName(i, VAR buf)` / `ColumnType(i)` | Result metadata (columns 0-based) |
| `stmt.ColumnInt(i)` / `ColumnReal(i)` / `ColumnText(i, VAR buf)` | Read column values by number |
| `stmt.ColumnBlob(i, VAR buf): LONGINT` | Copy as many of the value's bytes as fit into `buf` (no `0X` added) and return its whole length, so a caller can allocate a larger buffer and read it again; NULL has length 0 |
| `stmt.ColumnIsNull(i): BOOLEAN` | TRUE if the value is NULL; written once in `Db`, on `ColumnType` |
| `stmt.ColumnIndex(name): INTEGER` | 0-based number for a column name (case-insensitive), or -1 |
| `stmt.ColumnIntByName(n)` / `ColumnRealByName(n)` / `ColumnTextByName(n, VAR buf)` / `ColumnBlobByName(n, VAR buf)` / `ColumnTypeByName(n)` / `ColumnIsNullByName(n)` | Read column values by name; unknown name sets `conn.err` to `errRange` (and `ColumnIsNullByName` returns TRUE) |
| `stmt.BindBool(i, v)` / `ColumnBool(i): BOOLEAN` | A boolean, bound as 1 or 0, read as `ColumnInt(i) # 0` (section 2.9) |
| `stmt.BindDate(i, d)` / `BindDateTime(i, d)` | Bind a `Db.DateTime` as ISO 8601 text, `YYYY-MM-DD` or `YYYY-MM-DD HH:MM:SS[.ffffff]`; an invalid date or time sets `errRange` |
| `stmt.ColumnDateTime(i, VAR d)` | Parse a date or time stamp in ISO 8601 form into `d`; NULL gives all fields 0, and so does any other value, with `errRange` |
| `BindBoolByName`, `BindDateByName`, `BindDateTimeByName`, `ColumnBoolByName`, `ColumnDateTimeByName` | The same by name |

Column type codes: `typeNull`, `typeInt`, `typeReal`, `typeText`, `typeBlob`.
Error codes: `noError`, `errConnect`, `errSql`, `errRange`, `errDriver`, `errUnsupported`.

### 2.4 Conventions every driver must follow

- SQL text uses `?` or `:name` placeholders (never both in one statement). Every driver's `Prepare` passes the SQL through `Db.Translate`, which rewrites placeholders into the numbered form the database wants (`?1`, `?2`, … for SQLite; `$1`, `$2`, … for PostgreSQL) and fills `s.params` with the names. `Prepare` also sets `s.conn`.
- Each driver implements `ColumnName` (and `ColumnCount`), which is all the column-by-name readers need.
- Bind indexes are 1-based; result column indexes are 0-based (see [section 2.7](#27-why-are-parameters-1-based-and-columns-0-based)).
- Each driver operation begins by setting `c.err := noError`. On failure it sets `c.err` to an `err*` code and `c.msg` to the database's message.
- `Finalize` and `Close` are the exceptions: they leave `c.err` as it is, so that `Exec` (`Prepare`, `Step`, `Finalize`) can report an error from `Step`, and so that a loop's error survives finalizing its statement.
- `Step` returns TRUE when a row is available and FALSE when the statement is finished **or** failed. Callers check `c.err` after a stepping loop.
- A failed bind stops the statement from running. The driver reports it with `Db.SetBindError(s, code, msg)`, which sets `c.err` and `c.msg` and also remembers the statement's first such error. A later bind still clears `c.err`, but `Step` begins with `Db.BindFailed(s)`: if that is TRUE, `Step` runs nothing and returns FALSE, with the remembered error in `c.err` and `c.msg`, and the connection's `Changes` is 0. So a check after `Step` finds any failed bind.
- `Reset` keeps the parameters' values, so a program binds again only those that change. It calls `Db.ResetBindError(s)`, which forgets a failed bind only once `Step` has reported it, so that a `Reset` between the bind and `Step` does not hide the error.
- `ColumnText` copies into the caller's buffer and truncates if the buffer is too small. `ColumnBlob` does too, and returns the value's whole length.
- `Changes` counts only the rows the statement itself inserted, updated or deleted, and only once `Step` has returned FALSE. `Reset` sets it back to 0.
- The connection's `Changes` is set whenever a statement's `Step` returns FALSE at the end of its run: to that statement's `Changes`, or to 0 if the run failed. A statement that fails in `Prepare` never runs and leaves it as it was, so check `Exec`'s result before reading it. `Exec` steps its statement to the end, so a statement with `RETURNING` is counted whole.
- Errors are reported by status code and message, since Oberon-2 has no exceptions.

### 2.5 Example usage

```oberon
IMPORT Db, DbSqlite;      (* swap or add DbPostgres here *)

(* demo.db in the current directory; an absolute path is "sqlite:///path/to/demo.db" *)
IF ~Db.Open("sqlite:demo.db", conn) THEN (* report Db.lastError *) END;

IF ~conn.Prepare("SELECT id, name FROM person WHERE age >= :min_age ORDER BY id", st) THEN
  (* report conn.msg *)
END;
st.BindIntByName("min_age", 40);      (* or, with a ? placeholder: st.BindInt(1, 40) *)
WHILE st.Step() DO
  st.ColumnText(1, name);
  (* ... use st.ColumnInt(0) and name ... *)
END;
IF conn.err # Db.noError THEN (* report conn.msg *) END;
st.Finalize;
conn.Close
```

`DbDemo.Mod` is a complete version of this: create table, transactional inserts using named parameters, and a select using a positional parameter. To move it to PostgreSQL, change the URL and the driver import.

### 2.6 Named parameters and placeholder translation

Named parameters are written once, in `Db`, so the drivers get them without extra work:

1. `Db.Translate` scans the SQL once. Each `:name` becomes `?n` (SQLite) or `$n` (PostgreSQL), where `n` is the parameter's number, assigned in order of first appearance. A name that appears several times shares one number, so it is bound once.
2. The names are stored in `s.params`. `BindIntByName("min_age", 40)` looks the name up and calls the driver's numbered `BindInt`.
3. Plain `?` placeholders are numbered in order of appearance, so positional statements go through the same path.

`Translate` copies the following unchanged: text inside `'...'` and `"..."`, PostgreSQL's dollar-quoted strings (`$$ ... $$` and `$tag$ ... $tag$`), line comments (`--`) and block comments (`/* */`). It does not mistake a PostgreSQL cast such as `x::int` for a parameter. A dollar quote opens only at a `$` that does not follow a letter, digit, `_` or `$`, so `$1` and the `$` inside an identifier such as `a$b` are left alone. An unterminated quote, string or comment runs to the end of the SQL. `Translate` returns FALSE, and the driver reports an `errSql` error, if the output buffer is too small, there are more than 64 parameters, a name or a dollar quote's tag is longer than 31 characters, or `?` and `:name` are mixed in one statement.

Not handled: PostgreSQL operators that contain a question mark (some JSONB operators, such as `?|`). Avoid those in SQL that goes through `Db`, or use the equivalent functions (`jsonb_exists_any`).

SQLite supports `:name` natively, but the translation is used for both backends so that the rules are identical. The EmberSQL driver does not use it, because Firebird knows no numbered placeholders. EmberSQL takes `?` and `:name` itself, and the driver fills `s.params` from its list and applies the same limits. One rule differs: EmberSQL ignores case in a parameter's name, so `:a` and `:A` are one parameter, under the name written first. The TenonSQL driver does the same, for the same reasons: TenonSQL takes `?` and `:name` itself, ignores case, and knows no numbered placeholders.

### 2.7 Why are parameters 1-based and columns 0-based?

I copied the convention from the two C APIs, so that the drivers can pass indexes straight through:

- **Parameters are 1-based** because the SQL text numbers them that way: `?1` and `$1` in the statement refer to the first parameter. SQLite's `sqlite3_bind_*` functions and libpq's `$n` placeholders both start at 1, so `BindInt(1, …)` matches `$1` or `?1` in the statement.
- **Columns are 0-based** because a result row is addressed like an array: `sqlite3_column_*` and `PQgetvalue` both start at 0.

It is an inconsistency in the interface, and it is easy to trip over. Binding by name and reading columns by name both sidestep it. If you prefer, the interface could use one base for both, at the cost of a `+1` or `-1` inside every driver call. The choice is a matter of taste rather than a technical requirement.

### 2.8 Reading columns by name

Column values can be read by number or by name:

```oberon
st.ColumnTextByName("name", name);
id := st.ColumnIntByName("id");
```

Like binding by name, these are written once in `Db`, on top of two driver methods: `ColumnCount` and `ColumnName`. `ColumnIndex(name)` searches the column names and the typed reader then calls the driver's numbered reader.

- **Case-insensitive matching.** PostgreSQL folds unquoted names to lower case, while SQLite keeps them as written (`SELECT Id` gives a column called `Id` in SQLite and `id` in PostgreSQL). Case-insensitive matching means the same program works on both, and on EmberSQL, which gives an unquoted name in upper case.
- **Duplicate names.** If a join returns two columns with the same name, the first one is used. Alias the columns in the SQL (`a.id AS a_id`) if you need both.
- **Errors.** An unknown name sets `conn.err` to `errRange` and returns 0 or an empty string. `ColumnTypeByName` returns `typeNull` in that case, so check `conn.err` to tell that apart from a real NULL column.
- **Cost.** Each by-name call searches the column names. That is fine for ordinary use. In a loop over a large result, call `ColumnIndex` once before the loop and use the numbered readers inside it.

### 2.9 Booleans, dates and times

Neither SQLite nor the interface has a boolean or a date type code, and the two databases store such values differently. `Db` adds procedures for them, written once on top of the integer and text procedures, so no driver implements them:

```oberon
DateTime* = RECORD
  year*, month*, day*: INTEGER;      (* 1 .. 9999, 1 .. 12, 1 .. 31 *)
  hour*, minute*, second*: INTEGER;  (* 0 .. 23, 0 .. 59, 0 .. 59 *)
  microsecond*: LONGINT              (* 0 .. 999999 *)
END;
```

- **Booleans.** `BindBool` binds 1 or 0 with `BindInt`. SQLite stores the integer, and PostgreSQL accepts the text `1` or `0` for a `boolean` parameter. `ColumnBool` is `ColumnInt(i) # 0`, and the PostgreSQL driver reads a `boolean` as `typeInt` with the value 1 or 0, as SQLite stores it, so a comparison such as `SELECT a = b` reads the same on both.
- **Dates and time stamps.** `BindDate` binds `YYYY-MM-DD`, ignoring the time; `BindDateTime` binds `YYYY-MM-DD HH:MM:SS`, with `.ffffff` when the microseconds are not 0. Both check the date against the Gregorian calendar (leap years included) and the time's ranges, and set `errRange` instead of binding an invalid value. SQLite stores the text, which sorts and compares in date order and which its date functions understand. PostgreSQL takes it for a `date` or `timestamp`, and the driver sets `DateStyle` to `ISO` when it connects, so the server sends values back in the same form. `ColumnDateTime` parses `YYYY-MM-DD`, optionally followed by a space or `T`, `HH:MM`, `:SS` and a fraction of any length (digits beyond the sixth are dropped). A date alone has the time 00:00:00. A time zone offset is accepted only if it is zero (`Z`, `+00`, `+00:00`, `+0000`). Anything else, such as a time with another offset, gives all fields 0 and `errRange`, rather than a time silently shifted.
- `DateTime` has no time zone; its values are best kept in UTC. The PostgreSQL driver sets the session's `TimeZone` to `UTC` when it connects. A `timestamptz` then reads in UTC, with the offset `+00` that `ColumnDateTime` accepts, and a time stamp bound to a `timestamptz` parameter is taken as UTC, not as the server's local time. So `TIMESTAMP` and `TIMESTAMPTZ` columns both work, provided the program's values are UTC. The cost is that the session's SQL works in UTC too: `now()` displays in UTC, and `date_trunc('day', ...)` of a `timestamptz` cuts days at UTC midnight. A program that wants another zone can run `SET TimeZone` itself, and then a `timestamptz` reads with an offset that `ColumnDateTime` rejects. Converting to and from local time would need the zone database, which poDB does not have.

### 2.10 Queries read a batch at a time

`conn.PrepareQuery(sql, rows, VAR stmt)` prepares a query, a `SELECT` or `VALUES`, whose rows the database reads `rows` at a time, as `Step` needs them. Other statements can run on the connection while it is stepped, and `Reset` or `Finalize` partway costs nothing. On PostgreSQL that takes a cursor, which lives only in a transaction, so the rule for every driver is: step such a statement only between `Begin` and `Commit` or `Rollback`, and expect the transaction's end to end the query. After it, `Step` may give the rest of the batch it holds, then fails with `errSql`.

`ColumnCount` and `ColumnName` work before the first `Step`, as they do after `Prepare`.

`Db`'s default `PrepareQuery` checks `rows` and calls `Prepare`, which suits a database that computes each row as `Step` asks for it, as SQLite does. The PostgreSQL driver overrides it (section 3).

### 2.11 Whether others have changed the database

A program that keeps or shows what it has read can ask `conn.DataVersion(v)` now and then, which reads no table. If `v` is not what it was, another connection, in the same program or another, has committed a change, and it is time to read again.

- What `conn` changes itself does not count, nor does a change that is rolled back.
- Only numbers that the same connection gave can be compared, and only for equality.
- In a transaction that has read something the number stays, as does everything the connection can read. So ask outside one.
- It leaves `conn.Changes()` as it is.

SQLite and TenonSQL can tell. PostgreSQL, EmberSQL and DuckDB have nothing that answers this without counting the connection's own changes too, so their drivers keep `Db`'s default, which returns FALSE with `v` = 0 and `errUnsupported`. A program for those databases can keep a counter in a table of its own, or on PostgreSQL use `NOTIFY` outside `Db`.

## 3. What each driver has to do

### SQLite

| `Db` operation | SQLite C API |
|---|---|
| `Open` | `sqlite3_open_v2` |
| `Prepare` | `Db.Translate(sql, "?", …)`, then `sqlite3_prepare_v2` |
| `Bind*` | `sqlite3_bind_null`, `sqlite3_bind_int64`, `sqlite3_bind_double`, `sqlite3_bind_text`, `sqlite3_bind_blob` (`sqlite3_bind_zeroblob` for 0 bytes) |
| `Step` | `sqlite3_step` (`SQLITE_ROW` means a row, `SQLITE_DONE` means finished) |
| `Changes` | `sqlite3_changes64`, if `sqlite3_total_changes64` moved during the run (otherwise the count is another statement's); the connection's `Changes` is the last finished statement's, kept in the connection |
| `DataVersion` | `PRAGMA data_version` |
| `ColumnCount` / `ColumnName` | `sqlite3_column_count` / `sqlite3_column_name` |
| `Column*` | `sqlite3_column_type`, `_int64`, `_double`, `_text`, `_blob` and `_bytes` |
| `Reset` / `Finalize` | `sqlite3_reset` / `sqlite3_finalize` |
| `Close` | `sqlite3_close` |
| Error messages | `sqlite3_errmsg` |

### PostgreSQL (libpq)

| `Db` operation | libpq API |
|---|---|
| `Open` | `PQconnectdb` / `PQstatus`, then `SET DateStyle TO ISO; SET TimeZone TO 'UTC'` with `PQexec` |
| `Prepare` | `Db.Translate(sql, "$", …)`, then `PQprepare` with `nParams` = `s.params.n`, under a name unique on the connection (`podb_1`, `podb_2`, …), then `PQdescribePrepared` |
| `Bind*` | Collect parameters as text in the driver; numbers are formatted to text. `BindBlob`'s bytes go in binary format, the one exception to D6 |
| `Step` | First call sends the statement with `PQsendQueryPrepared` and asks for `PQsetChunkedRowsMode`; later calls advance a row cursor over the current chunk, and read the next with `PQgetResult` |
| `ColumnCount` / `ColumnName` | `PQnfields` / `PQfname` on the description, so they work before the first `Step` |
| `Changes` | `PQcmdTuples`, when `PQcmdStatus` is an `INSERT`, `UPDATE`, `DELETE` or `MERGE`; the connection's `Changes` is the last finished statement's, kept in the connection |
| `Column*` | `PQgetvalue`, `PQgetisnull`, `PQftype`; numbers are parsed from text, a `boolean`'s `t` or `f` reads as `1` or `0`, and `ColumnBlob` unescapes a `bytea` with `PQunescapeBytea` |
| `Commit` | `PQtransactionStatus`; if the transaction has failed, `ROLLBACK` and an error, since the server would answer `COMMIT` with success; else `COMMIT` |
| `PrepareQuery` | As `Prepare`, and also `PQprepare` of `DECLARE podb_cursor_<n> NO SCROLL CURSOR FOR <query>` under the name `podb_declare_<n>` |
| `Step` of a `PrepareQuery` statement | First call opens the cursor with `PQexecPrepared` of the `DECLARE`; a call that runs out of rows runs `FETCH <rows> FROM podb_cursor_<n>` with `PQexec`. A batch short of `rows` is the last, and closes the cursor |
| `Reset` | Discards the rest of the result (as below), and closes a `PrepareQuery` statement's cursor with `PQclosePortal` (libpq 17 or later) |
| `Finalize` | `PQclear`, `PQclosePortal` for an open cursor, then `PQclosePrepared` (libpq 17 or later), which deallocates the statement even in a failed transaction, where `DEALLOCATE` is refused |
| `Close` | `PQfinish` |
| Error messages | `PQerrorMessage` |

By default libpq returns the whole result set at once. The driver asks instead for chunks of 100 rows, so `Step` holds one chunk at a time and tracks the current row in it. While one statement's rows are arriving, the connection can run nothing else, so before any other command the driver reads the rest of that statement's results into memory, and the statement then steps through them. A query that fails partway gives the rows of the chunks before the error, then the error, as on SQLite. The command tag that `Changes` reads is on the last chunk if it is partly filled, and on the final result if not.

A `PrepareQuery` statement avoids that. Each `FETCH` finishes before `Step` returns, so the connection is free for other statements between batches, and stopping early reads nothing more. Its cursor is closed with `PQclosePortal`, not the SQL `CLOSE`: like `PQclosePrepared`, it works in a failed transaction, and it does nothing if the transaction's end has already closed the cursor, where `CLOSE` would fail and abort the program's next transaction. The `DECLARE` is prepared alongside the query itself because a `DECLARE`'s description has no columns.

### EmberSQL (Firebird embedded)

| `Db` operation | EmberSQL C API |
|---|---|
| `Open` | `ember_open` |
| `Prepare` | `ember_prepare` with the SQL as it is, then `ember_parameter_count` and `ember_parameter_name` to fill `s.params`, and `ember_bind_null` for each parameter |
| `Bind*` | By `ember_parameter_type`: `ember_bind_int64`, `_bool`, `_double`, `_number`, `_text`, `_blob`, or `_from_text` for a date, a time stamp and any other type given as text |
| `Step` | `ember_step`, after an `ember_reset` if the last run is over |
| `Changes` | `ember_changes`, once `ember_step` has given `EMBER_DONE` |
| `ColumnCount` / `ColumnName` | `ember_column_count` / `ember_column_name` |
| `Column*` | `ember_column_type` and `ember_column_null`, and `ember_column_text` or `ember_column_blob`; numbers are parsed from text, and a `BOOLEAN` reads as `1` or `0` |
| `ColumnDateTime` | As `Db` does it, except that a `TIMESTAMP WITH TIME ZONE` is read with `ember_column_datetime` and converted to UTC |
| `Reset` / `Finalize` | `ember_reset` / `ember_finalize`. Outside a transaction this commits a statement that changed something and is still on a row, so it can fail |
| `Close` | `ember_finalize` for each statement still open, then `ember_close` |
| Error messages | `ember_errmsg` |

EmberSQL never converts or rounds, so the driver converts, but only where the result is exact: an integer to a `DOUBLE PRECISION` that can hold it, 1 or 0 to a `BOOLEAN`, a real number to the shortest decimal that reads back the same. Anything else fails when it is bound, with `errRange` if the type cannot hold the value and `errSql` if the type is wrong. Rows are computed as `Step` asks for them, so `Db`'s own `PrepareQuery` suits it.

### DuckDB

| `Db` operation | DuckDB C API |
|---|---|
| `Open` | `duckdb_get_or_create_from_cache`, with one instance cache for the program, then `duckdb_connect` and `SET SESSION TimeZone = 'UTC'` |
| `Prepare` | `Db.Translate(sql, "$", …)`, then `duckdb_extract_statements` (to refuse several) and `duckdb_prepare_extracted_statement`, and `duckdb_bind_null` for each parameter |
| `Bind*` | `duckdb_bind_null`, `_int64`, `_double`, `_varchar_length`, `_blob` |
| `Step` | First call runs the statement with `duckdb_execute_prepared`; each call moves to the next row, and `duckdb_fetch_chunk` gives the next chunk of them |
| `Changes` | `duckdb_rows_changed`, or the number of rows returned if there is a `RETURNING` |
| `ColumnCount` / `ColumnName` | `duckdb_prepared_statement_column_count` / `_column_name`, without the column that DuckDB gives a statement with no result |
| `Column*` | `duckdb_vector_get_data` and `duckdb_vector_get_validity`; a value becomes text through `duckdb_create_<type>` and `duckdb_get_varchar` |
| `Commit` | `SELECT 1`, which fails if the transaction has; then `ROLLBACK` and an error, else `COMMIT` |
| `Reset` / `Finalize` | `duckdb_destroy_result` / `duckdb_destroy_prepare` |
| `Close` | Finalizes the statements still open, then `duckdb_disconnect` and `duckdb_close` |

The C part, `DbDuckdb.c`, does the reading, because DuckDB passes `duckdb_result` and other records by value. A result is held whole. DuckDB can stream one, but then refuses every other statement on the connection until it ends, so `PrepareQuery` is `Db`'s own.

### TenonSQL

| `Db` operation | TenonSQL C API |
|---|---|
| `Open` | `tenon_open`, with `TENON_OPEN_MEMORY` for `:memory:`, then `SET TIME ZONE` to UTC |
| `Prepare` | `tenon_prepare` with the SQL as it is, then `tenon_parameter_count` and `tenon_parameter_name` to fill `s.params`, and `tenon_bind_null` for each parameter |
| `Bind*` | By `tenon_parameter_type`: `tenon_bind_int64`, `_bool`, `_double`, `_text`, `_blob`, or `_from_text` for a real number in an exact type, and for a date, a time stamp and any other type given as text |
| `Step` | `tenon_step`, after a `tenon_reset` if the last run is over |
| `Changes` | `tenon_changes`, once `tenon_step` has given `TENON_DONE` |
| `DataVersion` | `tenon_data_version` |
| `ColumnCount` / `ColumnName` | `tenon_column_count` / `tenon_column_name` |
| `Column*` | `tenon_column_type` and `tenon_column_null`, and `tenon_column_int64`, `_double`, `_text` or `_blob`; a `NUMERIC` is parsed from text, and a `BOOLEAN` reads as `1` or `0` |
| `ColumnDateTime` | `tenon_column_datetime` for a date or a time stamp, in UTC if it has a time zone |
| `Commit` | `COMMIT`, and `ROLLBACK` if that fails and the transaction is still open |
| `Reset` / `Finalize` | `tenon_reset` / `tenon_finalize` |
| `Close` | `tenon_finalize` for each statement still open, then `tenon_close` |
| Error messages | `tenon_errmsg` |

The conversions are those of the EmberSQL driver: only where the result is exact. Rows are computed as `Step` asks for them, so `Db`'s own `PrepareQuery` suits it.

ODBC (for example unixODBC) is an alternative single driver that could cover both databases, at the cost of an extra layer and driver-manager configuration.

## 4. Portability limits a wrapper cannot remove

- **Auto-increment keys.** `INTEGER PRIMARY KEY` auto-increments in SQLite but not in PostgreSQL. The demo supplies ids explicitly. `INSERT ... RETURNING id` works on both (SQLite 3.35 or later).
- **Typing.** SQLite is loosely typed, while PostgreSQL enforces column types and is stricter about booleans, dates and quoting. Keep to plain `INTEGER`, `TEXT` and `REAL` columns while developing on SQLite, and test against PostgreSQL early. For booleans, dates and time stamps use `BOOLEAN`, `DATE` and `TIMESTAMP` with the procedures of section 2.9. For binary data declare the column `BYTEA`: it is PostgreSQL's type, and SQLite accepts the name and stores a bound BLOB unchanged. `BindBlob` sends binary data, which suits only such a column.
- **Placeholder syntax.** `Db.Translate` hides the `?` / `:name` / `$n` differences, but it is a simple scanner, not a full SQL parser (see section 2.6 for what it skips and what it does not handle).
- **Integer width.** The interface uses `HUGEINT` for integer values, which is 64 bits in poc under both size models, as are both databases' largest integers.
- **Reading a value as the wrong type.** SQLite converts any value to the type asked for: `ColumnInt` of the text `'abc'` is 0, with no error. The PostgreSQL driver parses the value's text, so `ColumnInt` of text that is not a number is 0 with `errRange`. Both truncate a real number toward zero for `ColumnInt`.
- **Dialect features.** Date and time functions, upsert syntax (`ON CONFLICT`), and concurrency and locking behaviour differ. Stay within the common SQL subset, or isolate dialect-specific statements in one module.
- **EmberSQL's SQL.** Firebird has no `TEXT`, `BYTEA`, `LIMIT`, `IF [NOT] EXISTS`, `VALUES` with several rows, or `SELECT` without `FROM`. A time stamp holds only multiples of 100 microseconds, and any other is refused. A table made in a transaction can be used only after `Commit`, and `Commit` is refused while a statement still has rows to give. The repository's `README.md` lists what to write instead.
- **TenonSQL's SQL.** It has `BLOB`, not `BYTEA`, compares only like with like (`id = '1'` is an error for an `INTEGER`), and wants one type for each parameter, known from the SQL. The repository's `README.md` lists what to write instead.
- **A failed statement in a transaction.** PostgreSQL and DuckDB undo the whole transaction, and refuse further statements in it. SQLite, EmberSQL and TenonSQL undo only the statement. In every driver `conn.Commit` returns TRUE only if the changes are saved.
- **Concurrency.** SQLite and TenonSQL allow one writer at a time. Only one process at a time can open a DuckDB file. PostgreSQL's multi-user behaviour may expose problems that never appear in single-user SQLite testing.
- **Result streaming.** The PostgreSQL driver streams a result in chunks, but only while the program runs no other statement on the connection. A statement run during a loop over another's rows makes the driver read the rest of the outer result into memory. For a very large result, use `conn.PrepareQuery` (section 2.10) or a second connection for the inner statements. `Reset` or `Finalize` partway through a `Prepare`d statement's result still reads and discards the rest of it.

## 5. Files

| File | Contents |
|---|---|
| `Db.Mod` | Abstract interface, driver registry, `Open`, placeholder translation, binding by name, columns by name |
| `DbDemo.Mod` | Example program using only `Db`, with named and positional parameters and columns read by name (assumes an Oakwood-style `Out` module; adjust to poc's runtime modules) |

Both are the original design and are not built. The implementation is elsewhere in the repository:

| File | Contents |
|---|---|
| `src/Db.Mod` | `Db`, started as a copy of `doc/Db.Mod` |
| `src/DbCStrings.Mod` | Copies a C string into an Oberon buffer, for the drivers |
| `src/DbSqlite.Mod` | The SQLite driver |
| `src/DbPostgres.Mod`, `src/DbPostgres.c` | The PostgreSQL driver, and its C part (`snprintf`, `strtoll`, the notice processor) |
| `src/DbEmbersql.Mod`, `src/DbEmbersql.c` | The EmberSQL driver, and its C part (numbers as text, time zones) |
| `src/DbDuckdb.Mod`, `src/DbDuckdb.c` | The DuckDB driver, and its C part (running statements and reading results) |
| `src/DbTenonsql.Mod`, `src/DbTenonsql.c` | The TenonSQL driver, and its C part (numbers as text) |
| `examples/DbDemo.Mod` | `DbDemo`, started as a copy of `doc/DbDemo.Mod` |
| `test/` | `Db`'s unit tests (on a mock driver), the conformance test every driver passes, tests of what only one driver does, and the PostgreSQL test cluster's scripts |

## 6. State of the implementation

The three steps that were planned here are done: `DbSqlite` was written first and runs `DbDemo`, `DbPostgres` followed, and one conformance test runs the same statements against both drivers and expects the same output from each.

### 6.1 Building and linking

poDB is built as six poc libraries, `db` (`Db`, `DbCStrings`), `db-sqlite` (`DbSqlite`), `db-postgres` (`DbPostgres`), `db-embersql` (`DbEmbersql`), `db-duckdb` (`DbDuckdb`) and `db-tenonsql` (`DbTenonsql`). The driver libraries are built with `-link -lsqlite3`, `-link -lpq`, `-link -lembersql`, `-link -lduckdb` and `-link -ltenonsql`, which poc records, so a program that uses them is linked with the C library without naming it:

```
poc -library db src/Db.Mod src/DbCStrings.Mod
poc -library-path . -link -lsqlite3 -library db-sqlite src/DbSqlite.Mod
poc -library-path . -link -lpq -library db-postgres src/DbPostgres.Mod
poc -library-path . -link -lembersql -library db-embersql src/DbEmbersql.Mod
poc -library-path . -link -lduckdb -library db-duckdb src/DbDuckdb.Mod
poc -library-path . -link -ltenonsql -library db-tenonsql src/DbTenonsql.Mod
poc -library-path <dir> DbDemo.Mod
```

poc compiles `DbPostgres.c` as `DbPostgres`'s C part because it lies beside `DbPostgres.Mod`. A program built from the sources rather than the libraries names the C libraries itself: `poc -import-path src -link -lsqlite3 -link -lpq DbDemo.Mod`. The repository's `GNUmakefile` builds each library under `-O2` and `-OC`, with and without `-g`, and `make install` installs them. It takes each C library's include and library directories from `pkg-config` (`SQLITE_FLAGS`, `PQ_FLAGS`, `EMBERSQL_FLAGS`, `DUCKDB_FLAGS`, `TENONSQL_FLAGS`; DuckDB's may come from `DUCKDB_DIR` instead), and they are recorded with the link arguments, so on the BSDs too a program that uses the libraries needs none of them.

### 6.2 Decisions

These were decided while planning the implementation (on 2026-10-27):

| | Decision |
|---|---|
| D1 | 64-bit integer values are `HUGEINT` in the public interface: `BindInt`, `BindIntByName`, `ColumnInt`, `ColumnIntByName`. `LONGINT` is only 32 bits under poc's default size model. |
| D2 | SQLite URLs are `sqlite:<path>`: `sqlite:demo.db` is relative, `sqlite:///abs/file.db` is absolute, and `sqlite::memory:` or `sqlite:///:memory:` is an in-memory database. |
| D3 | There is one poc library for `Db` and one for each driver, so a program that uses one database does not link the other's C library. |
| D4 | Parameters are numbered from 1 and columns from 0, as in section 2.7. |
| D5 | Each PostgreSQL prepared statement gets a name unique on its connection, and `Finalize` deallocates it with `PQclosePrepared` (libpq 17 or later). |
| D6 | PostgreSQL parameters and results use text format. |
| D7 | `doc/Db.Mod` and `doc/DbDemo.Mod` stay unchanged as part of the design, except for a note at the top of each (2026-12-10) that says so and points to its working copy and to section 6.3. |
| D8 | Decided on 2026-12-24 for the EmberSQL driver: the scheme is `embersql:`; time stamps finer than 100 microseconds are refused with `errRange`; column names stay as Firebird gives them, in upper case unless quoted; and one `Conformance` serves every driver. |
| D9 | Decided on 2026-12-25 for the DuckDB driver: the scheme is `duckdb:`; a result is held whole; in every driver `Commit` returns TRUE only if the changes are saved; and nested values give `errSql`. |
| D10 | Decided on 2027-01-01 for the TenonSQL driver: the scheme is `tenonsql:`; a value that its type cannot hold exactly is refused; the session is in UTC; and a `Commit` that fails rolls back. |
| D11 | Decided on 2027-01-02: `DataVersion` is in `Db`, for every driver, and a driver whose database cannot tell fails with `errUnsupported` (section 2.11). |

### 6.3 Where `src/Db.Mod` differs from `doc/Db.Mod`

- **`HUGEINT`** for integer values (D1), in the four procedures listed above.
- **`Finalize` and `Close` leave `c.err` as it is.** As first written, `Exec` lost an error from `Step` when it finalized the statement. Section 2.4 now states the rule.
- **Forward declarations.** poc requires a procedure, type-bound ones included, to be declared before it is called, so `Db.Mod` declares `Step` and `Finalize` with `PROCEDURE ^` before `Exec` uses them.
- **`LONGINT` indexes into character arrays.** Under poc's default size model `INTEGER` stops at 32767, and SQL text or a value can be longer. `Translate` and the name lookups index with `LONGINT`.
- **Column names up to 127 characters** (`maxColumnName`), not 63. PostgreSQL's limit is 63 bytes, but SQLite has none, and an expression gives a long name.
- **Streaming PostgreSQL results** (2026-10-27): the driver reads a result in chunks of 100 rows (`PQsetChunkedRowsMode`, libpq 17), as section 3 describes.
- **Additions to the interface** (2026-10-27): `typeBlob`, `BindBlob`, `ColumnBlob`, `Changes`, `ColumnIsNull`, and their `ByName` forms. `Translate` handles dollar-quoted strings.
- **Booleans, dates and times, and the connection's `Changes`** (2026-10-28): `DateTime`, `BindBool`, `BindDate`, `BindDateTime`, `ColumnBool`, `ColumnDateTime` and their `ByName` forms (section 2.9), and `Connection.Changes`. `Exec` now steps its statement to the end instead of once. The PostgreSQL driver reads a `boolean` as the integer 1 or 0.
- **`Reset` keeps the parameters, and time zones** (2026-10-28): the SQLite driver's `Reset` no longer clears the parameters, as the PostgreSQL driver's never did (section 2.4). The PostgreSQL driver sets `TimeZone` to `UTC`, and `ColumnDateTime` accepts a zero offset (section 2.9).
- **`PrepareQuery`** (2026-10-28): queries read a batch at a time through a PostgreSQL cursor (section 2.10).
- **Failed binds** (2026-12-24): `Step` refuses to run a statement after a failed bind and reports the first one (section 2.4), through `SetBindError`, `BindFailed` and `ResetBindError`. Before, the next bind or `Step` cleared the error and the statement ran without the value. The message for an unknown parameter name now includes the name.
- **`DataVersion`** (2027-01-02), and the error code `errUnsupported` (section 2.11).
- **`Db.Open`** checks the scheme's length before copying it, rejects a URL with no scheme, sets `lastError` to `""` on success, and sets it to a message if a driver returns NIL without one.

`examples/DbDemo.Mod` differs from `doc/DbDemo.Mod` only in its use of `HUGEINT`, in its default URL (`sqlite:demo.db`, a file in the current directory, where `sqlite:///demo.db` named `/demo.db`), in taking an optional URL from the command line, in importing both drivers, and in deleting the table's rows first so that it can run twice on one file.

### 6.4 Not done

- Finalizers that close a connection or statement the program forgot. They would tie the drivers to poc's `GarbageCollectedHeap` and are left for later.
- An ODBC driver, and the BSDs.

## Sources

- [tkurtbond/peaseblossom](https://github.com/tkurtbond/peaseblossom)
- [Accessing ODBC Databases from Oberon Programs](https://ssw.jku.at/Research/Reports/Report9.html)
- [An Oberon-2 Binding for the ODMG-93 Standard](https://ssw.jku.at/Research/Papers/Kna98d.html)
- [Optimizing Oberon-2 Compiler](https://www.sourceforge.net/projects/ooc/)
- [Persistent Objects in Java Code (PObjects)](https://sourceforge.net/p/pobjects-java/code)
