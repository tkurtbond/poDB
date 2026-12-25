MODULE TestDuckdb;
(* Tests of what only the DuckDB driver does, run with the path, not the
   URL, of a file that does not exist yet:

     TestDuckdb test.duckdb

   DuckDB's messages may change, so only the driver's own are printed. *)

IMPORT Db, Out, Args, DbDuckdb;

VAR
  path, url: ARRAY 256 OF CHAR;
  conn, other: Db.Connection;

PROCEDURE Heading (title: ARRAY OF CHAR);
BEGIN
  Out.Ln; Out.String("== "); Out.String(title); Out.Ln
END Heading;

PROCEDURE Check (label: ARRAY OF CHAR; ok: BOOLEAN);
(* label: ok, or label: FAIL with the connection's error *)
BEGIN
  Out.String(label); Out.String(": ");
  IF ok THEN Out.String("ok")
  ELSE
    Out.String("FAIL err="); Out.Int(conn.err, 0); Out.String(" "); Out.String(conn.msg)
  END;
  Out.Ln
END Check;

PROCEDURE Setup (sql: ARRAY OF CHAR);
(* Run sql, which the tests depend on, and stop if it fails. *)
BEGIN
  IF ~conn.Exec(sql) THEN
    Out.String("setup failed: "); Out.String(sql); Out.Ln;
    Out.String("  "); Out.String(conn.msg); Out.Ln;
    HALT(1)
  END
END Setup;

PROCEDURE Prepare (sql: ARRAY OF CHAR; VAR s: Db.Statement);
(* Prepare sql, which the tests depend on, and stop if that fails. *)
BEGIN
  IF ~conn.Prepare(sql, s) THEN
    Out.String("prepare failed: "); Out.String(sql); Out.Ln;
    Out.String("  "); Out.String(conn.msg); Out.Ln;
    HALT(1)
  END
END Prepare;

PROCEDURE Join (a, b, c: ARRAY OF CHAR; VAR out: ARRAY OF CHAR);
(* out := a followed by b and c *)
  VAR i, k: LONGINT;
BEGIN
  i := 0;
  k := 0; WHILE a[k] # 0X DO out[i] := a[k]; INC(i); INC(k) END;
  k := 0; WHILE b[k] # 0X DO out[i] := b[k]; INC(i); INC(k) END;
  k := 0; WHILE c[k] # 0X DO out[i] := c[k]; INC(i); INC(k) END;
  out[i] := 0X
END Join;

PROCEDURE Rows (c: Db.Connection): HUGEINT;
(* the number of rows in the table t, as c sees it, or -1 *)
  VAR s: Db.Statement; n: HUGEINT;
BEGIN
  n := -1;
  IF c.Prepare("SELECT COUNT(*) FROM t", s) THEN
    IF s.Step() THEN n := s.ColumnInt(0) END;
    s.Finalize
  END;
  RETURN n
END Rows;


(* ---- Opening ---- *)

PROCEDURE NoOpen (url: ARRAY OF CHAR);
(* Open url, which should fail with a message of the driver's own. *)
  VAR c: Db.Connection;
BEGIN
  Out.String(url); Out.String(": ");
  IF Db.Open(url, c) THEN Out.String("FAIL: opened"); c.Close ELSE Out.String(Db.lastError) END;
  Out.Ln
END NoOpen;

PROCEDURE TestOpen;
  VAR a, b: Db.Connection; ok: BOOLEAN;
BEGIN
  Heading("Opening");
  NoOpen("duckdb:");
  NoOpen("duckdb://host/file.duckdb");
  NoOpen("duckdb://");
  Check("no such directory", ~Db.Open("duckdb:///nosuch/file.duckdb", a) & (a = NIL) & (Db.lastError # ""));
  ok := Db.Open("duckdb::memory:", a) & Db.Open("duckdb:///:memory:", b);
  Check("two in-memory databases", ok);
  Check("are separate", a.Exec("CREATE TABLE t (i INTEGER)") & (Rows(a) = 0) & (Rows(b) = -1));
  a.Close; b.Close;

  Setup("CREATE TABLE t (i INTEGER)");
  Setup("INSERT INTO t VALUES (1)");
  Check("a second connection to the file shares it", Rows(other) = 1);
  Check("both write", other.Exec("INSERT INTO t VALUES (2)") & conn.Exec("INSERT INTO t VALUES (3)")
    & (Rows(conn) = 3) & (Rows(other) = 3))
END TestOpen;


(* ---- Statements ---- *)

PROCEDURE NoPrepare (label, sql: ARRAY OF CHAR);
(* Prepare sql, which should fail with a message of the driver's own. *)
  VAR s: Db.Statement;
BEGIN
  Out.String(label); Out.String(": ");
  IF conn.Prepare(sql, s) THEN Out.String("FAIL: prepared"); s.Finalize
  ELSE Out.String("err="); Out.Int(conn.err, 0); Out.String(" "); Out.String(conn.msg)
  END;
  Out.Ln
END NoPrepare;

PROCEDURE Columns (sql: ARRAY OF CHAR);
(* Print the columns of sql's result, without running it. *)
  VAR s: Db.Statement; i: INTEGER; name: ARRAY 32 OF CHAR;
BEGIN
  Prepare(sql, s);
  Out.String("  "); Out.String(sql); Out.String(":");
  FOR i := 0 TO s.ColumnCount() - 1 DO s.ColumnName(i, name); Out.String(" "); Out.String(name) END;
  Out.Ln;
  s.Finalize
END Columns;

PROCEDURE Changes (sql: ARRAY OF CHAR);
(* Run sql and print its rows and what Changes gives. *)
  VAR s: Db.Statement; rows: LONGINT;
BEGIN
  Prepare(sql, s);
  rows := 0;
  WHILE s.Step() DO INC(rows) END;
  Out.String("  "); Out.String(sql); Out.String(": rows="); Out.Int(rows, 0);
  Out.String(" Changes="); Out.Int(s.Changes(), 0); Out.String(" err="); Out.Int(conn.err, 0); Out.Ln;
  s.Finalize
END Changes;

PROCEDURE TestStatements;
  VAR s: Db.Statement; ok: BOOLEAN;
BEGIN
  Heading("Statements");
  NoPrepare("nothing", "  -- nothing");
  NoPrepare("two statements", "SELECT 1; SELECT 2");
  NoPrepare("? and :name", "SELECT i FROM t WHERE i = ? OR i = :i");
  NoPrepare("an untranslated placeholder", "SELECT i FROM t WHERE i = $1");
  Prepare("SELECT i FROM t; ; -- and a comment", s);
  s.Finalize;
  Check("semicolons and a comment after it", conn.err = Db.noError);
  Columns("INSERT INTO t VALUES (4)");
  Columns("INSERT INTO t VALUES (4) RETURNING i");
  Columns("BEGIN");
  Columns('SELECT COUNT(*) AS "Count" FROM t');
  Changes("INSERT INTO t VALUES (4), (5)");
  Changes("INSERT INTO t VALUES (6), (7) RETURNING i");
  Changes("DELETE FROM t WHERE i > 3 RETURNING i");
  Changes("CREATE TABLE u AS SELECT i FROM t");
  Changes("SELECT i FROM u");
  Prepare("SELECT ? IS NULL", s);
  Check("a parameter never bound is NULL", s.Step() & s.ColumnBool(0));
  s.Finalize;
  Prepare("INSERT INTO t VALUES (?)", s);
  s.BindText(1, "x");
  ok := conn.err = Db.noError;
  Check("text for an integer fails in Step", ok & ~s.Step() & (conn.err = Db.errSql));
  s.Reset;
  s.BindText(1, "12");
  Check("unless it is a number", ~s.Step() & (conn.err = Db.noError) & (s.Changes() = 1));
  s.Finalize;
  Setup("DELETE FROM t WHERE i = 12")
END TestStatements;


(* ---- Transactions ---- *)

PROCEDURE TestTransactions;
  VAR ok: BOOLEAN;
BEGIN
  Heading("Transactions");
  ok := conn.Begin() & conn.Exec("INSERT INTO t VALUES (100)");
  Check("a statement that cannot be prepared", ok & ~conn.Exec("SELECT nosuch"));
  Check("fails the transaction", ~conn.Exec("SELECT 1") & (conn.err = Db.errSql));
  Out.String("commit: ");
  IF conn.Commit() THEN Out.String("TRUE") ELSE Out.String("FALSE") END;
  Out.String(" err="); Out.Int(conn.err, 0); Out.String(" "); Out.String(conn.msg); Out.Ln;
  Check("nothing was saved", Rows(conn) = 3);
  Check("the connection works", conn.Begin() & conn.Exec("INSERT INTO t VALUES (100)") & conn.Commit());
  Check("and saves", Rows(other) = 4);
  Check("commit without a transaction fails", ~conn.Commit() & (conn.err = Db.errSql));
  Setup("DELETE FROM t WHERE i = 100")
END TestTransactions;


(* ---- Types ---- *)

PROCEDURE Show (expression: ARRAY OF CHAR);
(* Print how expression's value reads. *)
  VAR s: Db.Statement; sql, text: ARRAY 200 OF CHAR; v: HUGEINT;
BEGIN
  Join("SELECT ", expression, "", sql);
  Prepare(sql, s);
  Out.String("  "); Out.String(expression); Out.String(": ");
  IF s.Step() THEN
    Out.String("type="); Out.Int(s.ColumnType(0), 0);
    s.ColumnText(0, text);
    IF conn.err = Db.noError THEN Out.String(" ["); Out.String(text); Out.String("]")
    ELSE Out.String(" err="); Out.Int(conn.err, 0)
    END;
    v := s.ColumnInt(0);
    Out.String(" int="); Out.Int(v, 0);
    IF conn.err # Db.noError THEN Out.String(" err="); Out.Int(conn.err, 0) END
  ELSE Out.String("no row")
  END;
  Out.Ln;
  s.Finalize
END Show;

PROCEDURE TestTypes;
  VAR s: Db.Statement; d: Db.DateTime; r: LONGREAL; blob: ARRAY 8 OF CHAR; n: LONGINT;
      text: ARRAY 64 OF CHAR; ok: BOOLEAN;
BEGIN
  Heading("Types");
  Show("TRUE"); Show("(-128)::TINYINT"); Show("(-32768)::SMALLINT"); Show("(-2147483648)::INTEGER");
  Show("255::UTINYINT"); Show("65535::USMALLINT"); Show("4294967295::UINTEGER");
  Show("18446744073709551615::UBIGINT");
  Show("170141183460469231731687303715884105727::HUGEINT");
  Show("340282366920938463463374607431768211455::UHUGEINT");
  Show("1.5::FLOAT"); Show("2.7e0"); Show("-2.7e0"); Show("1e300"); Show("'nan'::DOUBLE");
  Show("-12.34::DECIMAL(4, 2)"); Show("-12345.67::DECIMAL(9, 2)");
  Show("9007199254740993.99::DECIMAL(18, 2)"); Show("-12345678901234567890.12::DECIMAL(38, 2)");
  Show("'12'"); Show("'abc'"); Show("'1.5e3'"); Show("''");
  Show("'exactly 12 c'"); Show("'a string of more than twelve characters'");
  Show("DATE '2026-10-28'"); Show("TIME '14:30:05.000001'"); Show("TIMESTAMP '2026-10-28 14:30:05.000001'");
  Show("TIMESTAMP_S '2026-10-28 14:30:05'"); Show("TIMESTAMP_MS '2026-10-28 14:30:05.001'");
  Show("TIMESTAMP_NS '2026-10-28 14:30:05.000000001'"); Show("TIMESTAMPTZ '2026-10-28 14:30:05+02'");
  Show("TIMETZ '14:30:05+02'"); Show("INTERVAL 3 DAY");
  Show("'e4eaaaf2-d142-11e1-b3e4-080027620cdd'::UUID"); Show("'b'::ENUM('a', 'b')");
  Show("[1, 2]"); Show("{'a': 1}"); Show("CAST([1, 2] AS VARCHAR)"); Show("NULL::INTEGER[]");

  Prepare("SELECT 2::DECIMAL(9, 2) / 3, 9007199254740993, 'x'", s);
  ok := s.Step();
  r := s.ColumnReal(1);
  Check("an integer as a real", ok & (r = 9007199254740992.0D0) & (conn.err = Db.noError));
  r := s.ColumnReal(2);
  Check("text that is no number as a real", (r = 0) & (conn.err = Db.errRange));
  s.Finalize;

  (* the text's characters, not DuckDB's \x escapes *)
  Setup("CREATE TABLE b (b BLOB)");
  Prepare("INSERT INTO b VALUES (?)", s);
  s.BindText(1, "\x41");
  ok := ~s.Step() & (conn.err = Db.noError);
  s.Finalize;
  Prepare("SELECT b FROM b", s);
  ok := ok & s.Step();
  n := s.ColumnBlob(0, blob);
  Check("text bound to a BLOB", ok & (n = 4) & (blob[0] = "\") & (blob[3] = "1"));
  s.Finalize;
  Prepare("SELECT ?", s);
  text[0] := 0FFX; text[1] := 0X;
  s.BindText(1, text);
  Check("text that is not UTF-8", conn.err = Db.errSql);
  s.Finalize;

  Prepare("SELECT CAST(? AS TIMESTAMPTZ), CAST(? AS TIMESTAMPTZ) = TIMESTAMPTZ '2026-10-28 14:30:05+00'", s);
  d.year := 2026; d.month := 10; d.day := 28; d.hour := 14; d.minute := 30; d.second := 5; d.microsecond := 0;
  s.BindDateTime(1, d); s.BindDateTime(2, d);
  ok := s.Step();
  s.ColumnDateTime(0, d);
  Check("a time stamp bound to a TIMESTAMPTZ is UTC", ok & (d.hour = 14) & (conn.err = Db.noError) & s.ColumnBool(1));
  s.Finalize
END TestTypes;


(* ---- Close ---- *)

PROCEDURE TestClose;
  VAR s1, s2, s3: Db.Statement; again: Db.Connection; ok: BOOLEAN;
BEGIN
  Heading("Close");
  ok := conn.Begin() & conn.Exec("INSERT INTO t VALUES (200)");
  Prepare("SELECT i FROM t", s1); Prepare("SELECT i FROM t", s2); Prepare("SELECT i FROM t", s3);
  ok := ok & s1.Step() & s3.Step();
  s2.Finalize;
  conn.Close;
  Check("the open transaction was rolled back", ok & (Rows(other) = 3));
  Check("Step afterwards", ~s1.Step() & (conn.err = Db.errSql));
  s1.Finalize; s3.Finalize;
  Check("Prepare afterwards", ~conn.Prepare("SELECT 1", s1) & (conn.err = Db.errSql));
  Check("Commit afterwards", ~conn.Commit() & (conn.err = Db.errSql));
  conn.Close; other.Close;
  Check("open again", Db.Open(url, again) & (Rows(again) = 3));
  again.Close
END TestClose;

BEGIN
  IF Args.argc > 1 THEN Args.Get(1, path) ELSE path := "test.duckdb" END;
  Join("duckdb:", path, "", url);
  IF ~Db.Open(url, conn) THEN
    Out.String("cannot open the database: "); Out.String(Db.lastError); Out.Ln; HALT(1)
  END;
  Join("duckdb:./", path, "", url);   (* another name for the same file *)
  IF ~Db.Open(url, other) THEN
    Out.String("cannot open the database again: "); Out.String(Db.lastError); Out.Ln; HALT(1)
  END;
  TestOpen;
  TestStatements;
  TestTransactions;
  TestTypes;
  TestClose
END TestDuckdb.
