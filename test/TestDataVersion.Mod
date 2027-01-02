MODULE TestDataVersion;
(* Tests of Connection.DataVersion, in the drivers that implement it, with two
   connections to one file, which must not exist yet:

     TestDataVersion sqlite:test.db
     TestDataVersion tenonsql:test.tenon

   The output is the same for both. *)

IMPORT Db, Out, Args, DbSqlite, DbTenonsql;

VAR
  url: ARRAY 256 OF CHAR;
  conn, other: Db.Connection;
  last, v: HUGEINT;
  ok: BOOLEAN;

PROCEDURE Check (label: ARRAY OF CHAR; ok: BOOLEAN);
(* label: ok, or label: FAIL with both connections' errors *)
BEGIN
  Out.String(label); Out.String(": ");
  IF ok THEN Out.String("ok")
  ELSE
    Out.String("FAIL err="); Out.Int(conn.err, 0); Out.String(" "); Out.String(conn.msg);
    Out.String("; other err="); Out.Int(other.err, 0); Out.String(" "); Out.String(other.msg)
  END;
  Out.Ln
END Check;

PROCEDURE Same (): BOOLEAN;
(* TRUE if conn's number is still last. *)
  VAR now: HUGEINT;
BEGIN
  RETURN conn.DataVersion(now) & (now = last)
END Same;

PROCEDURE Changed (): BOOLEAN;
(* TRUE if conn's number is not last any more; last is then the new one. *)
  VAR now: HUGEINT; ok: BOOLEAN;
BEGIN
  ok := conn.DataVersion(now) & (now # last);
  last := now;
  RETURN ok
END Changed;

PROCEDURE CountRows (c: Db.Connection): HUGEINT;
(* The rows of t, or -1 if it cannot be read. *)
  VAR s: Db.Statement; n: HUGEINT;
BEGIN
  n := -1;
  IF c.Prepare("SELECT COUNT(*) FROM t", s) THEN
    IF s.Step() THEN n := s.ColumnInt(0) END;
    s.Finalize
  END;
  RETURN n
END CountRows;

BEGIN
  IF Args.argc > 1 THEN Args.Get(1, url) ELSE url := "sqlite:test.db" END;
  IF ~Db.Open(url, conn) OR ~Db.Open(url, other) THEN
    Out.String("cannot open the database: "); Out.String(Db.lastError); Out.Ln; HALT(1)
  END;
  Check("create", conn.Exec("CREATE TABLE t (id INTEGER)"));
  Check("the first number", conn.DataVersion(last));
  Check("the same again", Same());
  Check("its own change does not count", conn.Exec("INSERT INTO t VALUES (1)") & Same());
  Check("another's does", other.Exec("INSERT INTO t VALUES (2)") & Changed());
  Check("but only once", Same());
  Check("nor one that is rolled back", other.Begin() & other.Exec("DELETE FROM t") & other.Rollback() & Same());
  Check("in a transaction, not before the commit",
    other.Begin() & other.Exec("INSERT INTO t VALUES (3)") & Same());
  Check("and after it", other.Commit() & Changed());
  Check("a new table counts", other.Exec("CREATE TABLE u (id INTEGER)") & Changed());

  (* SQLite lets others commit while conn reads only in this mode; TenonSQL
     always does, and refuses the statement *)
  IF conn.Exec("PRAGMA journal_mode = WAL") THEN END;
  ok := conn.DataVersion(last);
  ok := ok & conn.Begin() & (CountRows(conn) = 3) & other.Exec("INSERT INTO t VALUES (4)");
  Check("it stays in a transaction that has read", ok & Same() & (CountRows(conn) = 3));
  Check("and changes after it", conn.Commit() & Changed() & (CountRows(conn) = 4));

  conn.Close;
  v := 7;
  Check("a closed connection has none", ~conn.DataVersion(v) & (conn.err = Db.errSql) & (v = 0));
  other.Close
END TestDataVersion.
