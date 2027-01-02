MODULE TestTenonsql;
(* Tests of what only the TenonSQL driver does, run with the path, not the
   URL, of a file that does not exist yet:

     TestTenonsql test.tenon

   They cover the conversions between Db's types and TenonSQL's strict ones,
   the refusals where a value would be changed, the names of columns and
   parameters, a transaction that a full disk undoes, and Close with
   statements still open.  TenonSQL's messages may change, so only the
   driver's own are printed. *)

IMPORT SYSTEM, Db, Out, Args, DbTenonsql;

CONST
  fileSizeLimit = 1;      (* sys/resource.h: RLIMIT_FSIZE *)
  fileSizeSignal = 25;    (* signal.h: SIGXFSZ *)
  ignore = 1;             (* signal.h: SIG_IGN *)

VAR
  path, url: ARRAY 256 OF CHAR;
  conn, other: Db.Connection;

PROCEDURE ["C", "getrlimit"] GetLimit (which: SYSTEM.INT32; limit: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "setrlimit"] SetLimit (which: SYSTEM.INT32; limit: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "signal"] Signal (number: SYSTEM.INT32; action: SYSTEM.ADDRESS): SYSTEM.ADDRESS;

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
(* the number of rows in the table runs, as c sees it, or -1 *)
  VAR s: Db.Statement; n: HUGEINT;
BEGIN
  n := -1;
  IF c.Prepare("SELECT COUNT(*) FROM runs", s) THEN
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
  NoOpen("tenonsql:");
  NoOpen("tenonsql://host/file.db");
  NoOpen("tenonsql://");
  Check("no such directory", ~Db.Open("tenonsql:///nosuch/file.db", a) & (a = NIL) & (Db.lastError # ""));
  ok := Db.Open("tenonsql::memory:", a) & Db.Open("tenonsql:///:memory:", b);
  Check("two in-memory databases", ok);
  Check("are separate", a.Exec("CREATE TABLE runs (i INTEGER)") & (Rows(a) = 0) & (Rows(b) = -1));
  a.Close; b.Close;
  Check("a second connection to the file shares it", Rows(other) = 0)
END TestOpen;


(* ---- Statements and names ---- *)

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

PROCEDURE TestStatements;
  VAR s: Db.Statement; name: ARRAY 32 OF CHAR; i: INTEGER; sql: ARRAY 512 OF CHAR; k: INTEGER;
BEGIN
  Heading("Statements and names");
  NoPrepare("nothing", "  -- nothing");
  NoPrepare("two statements", "SELECT id FROM types; SELECT id FROM types");
  NoPrepare("two with an empty one between", "SELECT id FROM types; ; /* */ ; SELECT id FROM types");
  NoPrepare("a second that is wrong", "SELECT id FROM types; SELEC");
  NoPrepare("? and :name", "SELECT id FROM types WHERE id = ? OR id = :id");
  NoPrepare("a name of 32 characters", "SELECT id FROM types WHERE id = :a2345678901234567890123456789012");
  sql := "SELECT id FROM types WHERE id IN (?"; i := 0;
  WHILE sql[i] # 0X DO INC(i) END;
  FOR k := 2 TO 65 DO sql[i] := ","; sql[i + 1] := "?"; INC(i, 2) END;
  sql[i] := ")"; sql[i + 1] := 0X;
  NoPrepare("65 parameters", sql);
  Prepare("SELECT id FROM types; ; -- and a comment", s);
  s.Finalize;
  Check("blanks, semicolons and a comment after it", conn.err = Db.noError);

  Prepare('SELECT id, id AS mixed_Case, id AS "Mixed", id + 1 FROM types WHERE id = :id OR id = :other_Id OR id = :ID', s);
  Out.String("columns:");
  FOR i := 0 TO s.ColumnCount() - 1 DO
    s.ColumnName(i, name); Out.String(" ["); Out.String(name); Out.String("]")
  END;
  Out.Ln;
  Check("found in either case", (s.ColumnIndex("MIXED_case") = 1) & (s.ColumnIndex("Id") = 0));
  Check("parameters", (s.params.n = 2) & (s.ParamIndex("id") = 1) & (s.ParamIndex("other_Id") = 2)
    & (s.ParamIndex("ID") = 0));
  s.Finalize;
  Check("one name for two types is refused",
    ~conn.Prepare("SELECT id FROM types WHERE id = :a AND big = :a", s) & (conn.err = Db.errSql));

  Setup("CREATE PROCEDURE twice (IN n INTEGER, OUT m INTEGER) BEGIN ATOMIC SET m = n * 2; END");
  Prepare("CALL twice(?, ?)", s);
  s.BindInt(1, 21);
  Check("CALL gives its OUT as a row", s.Step() & (s.ColumnInt(0) = 42) & ~s.Step() & (conn.err = Db.noError));
  s.Finalize
END TestStatements;


(* ---- Conversions ---- *)

PROCEDURE Show (column: ARRAY OF CHAR; s: Db.Statement);
(* Step s, an UPDATE of column with its parameter bound, and print what is
   then in the column, or the error if it was refused. *)
  VAR q: Db.Statement; sql: ARRAY 64 OF CHAR; text: ARRAY 64 OF CHAR; i, k: INTEGER; err: INTEGER;
BEGIN
  err := conn.err;
  IF s.Step() OR (conn.err # Db.noError) THEN
    IF err = Db.noError THEN Out.String("at Step: ") END;
    Out.String("err="); Out.Int(conn.err, 0)
  ELSE
    sql := "SELECT "; i := 7; k := 0;
    WHILE column[k] # 0X DO sql[i] := column[k]; INC(i); INC(k) END;
    sql[i] := 0X;
    k := 0; text := " FROM types";
    WHILE text[k] # 0X DO sql[i] := text[k]; INC(i); INC(k) END;
    sql[i] := 0X;
    Prepare(sql, q);
    IF q.Step() THEN
      q.ColumnText(0, text); Out.String("type="); Out.Int(q.ColumnType(0), 0);
      Out.String(" ["); Out.String(text); Out.String("]")
    END;
    q.Finalize
  END;
  Out.Ln;
  s.Finalize
END Show;

PROCEDURE Update (column: ARRAY OF CHAR; VAR s: Db.Statement);
(* Prepare an UPDATE of column. *)
  VAR sql, rest: ARRAY 64 OF CHAR; i, k: INTEGER;
BEGIN
  sql := "UPDATE types SET "; i := 17; k := 0;
  WHILE column[k] # 0X DO sql[i] := column[k]; INC(i); INC(k) END;
  rest := " = ?"; k := 0;
  WHILE rest[k] # 0X DO sql[i] := rest[k]; INC(i); INC(k) END;
  sql[i] := 0X;
  Prepare(sql, s);
  Out.String("  "); Out.String(column); Out.String(" := ")
END Update;

PROCEDURE Int (column: ARRAY OF CHAR; v: HUGEINT);
  VAR s: Db.Statement;
BEGIN
  Update(column, s); Out.Int(v, 0); Out.String(": "); s.BindInt(1, v); Show(column, s)
END Int;

PROCEDURE Real (column, shown: ARRAY OF CHAR; v: LONGREAL);
  VAR s: Db.Statement;
BEGIN
  Update(column, s); Out.String(shown); Out.String(": "); s.BindReal(1, v); Show(column, s)
END Real;

PROCEDURE Text (column, v: ARRAY OF CHAR);
  VAR s: Db.Statement;
BEGIN
  Update(column, s); Out.String("'"); Out.String(v); Out.String("': "); s.BindText(1, v); Show(column, s)
END Text;

PROCEDURE TestConversions;
  VAR s: Db.Statement; zero, inf: LONGREAL; x: REAL;
BEGIN
  Heading("Integers bound");
  Int("small", 32767); Int("small", 32768); Int("big", MIN(HUGEINT));
  Int("num", 12); Int("num", 10000000); Int("wide", MAX(HUGEINT)); Int("dbl", 12);
  Int("dbl", 9007199254740992); Int("dbl", 9007199254740993); Int("dbl", MAX(HUGEINT)); Int("dbl", MIN(HUGEINT));
  Int("flt", 16777216); Int("flt", 16777217);
  Int("bool", 1); Int("bool", 0); Int("bool", 2);
  Int("txt", -12); Int("bin", 12); Int("d", 12); Int("span", 12); Int("own", 12);
  Heading("Real numbers bound");
  Real("dbl", "0.1", 0.1D0); Real("num", "12.1", 12.1D0); Real("num", "-12.25", -12.25D0);
  Real("num", "12.125", 12.125D0); Real("num", "1e7", 1.0D7); Real("num", "1e300", 1.0D300);
  Real("num", "0", 0.0D0); Real("num", "-0.5", -0.5D0);
  Real("fine", "0.00001", 0.00001D0); Real("fine", "1.5e-7", 1.5D-7); Real("fine", "5e-324", 4.9406564584124654D-324);
  (* the shortest number that reads as the same LONGREAL: the second is ...456.8 *)
  Real("wide", "1e23", 1.0D23); Real("wide", "1234567890123456.75", 1234567890123456.75D0);
  Real("small", "3.0", 3.0D0); Real("small", "2.5", 2.5D0); Real("small", "300", 300.0D0);
  Real("flt", "0.5", 0.5D0); Real("flt", "0.1", 0.1D0);
  x := 0.1; Real("flt", "0.1 from a REAL", x);
  Real("bool", "1.0", 1.0D0); Real("txt", "0.1", 0.1D0); Real("bin", "1.0", 1.0D0);
  inf := 1.0D300; zero := 1.0D300; inf := inf * zero;
  Real("num", "infinity", inf); Real("dbl", "infinity", inf);
  Heading("Text bound");
  Text("small", "12"); Text("small", "x"); Text("small", "40000"); Text("num", "12.50"); Text("num", "12.505");
  Text("num", "-1.25e1"); Text("num", "5e-3"); Text("num", "1e"); Text("small", "1.2e3"); Text("small", "1e-1");
  Text("dbl", "1.5e3"); Text("bool", "TRUE"); Text("bool", "0"); Text("bool", "yes");
  Text("txt", "1234567890"); Text("txt", "12345678901");
  Text("bin", "616263");   (* the characters, not hexadecimal *)
  Text("d", "2026-10-28"); Text("d", "2026-10-28 00:00:00"); Text("d", "2026-10-28 14:30:05"); Text("d", "2026-02-30");
  Text("ts", "2026-10-28"); Text("ts", "2026-10-28 14:30:05"); Text("ts", "2026-10-28 14:30:05.000001");
  Text("ts0", "2026-10-28 14:30:05"); Text("ts0", "2026-10-28 14:30:05.5"); Text("ts", "today");
  Text("tz", "2026-10-28"); Text("tz", "2026-10-28 14:30:05"); Text("tz", "2026-10-28 14:30:05.5");
  Text("tz", "2026-10-28 14:30:05+01:00"); Text("tz", "2026-10-28 14:30:05.5-05:00");
  Text("tm", "17:30:00"); Text("span", "3"); Text("own", "12");
  Prepare("UPDATE types SET txt = ?", s);
  s.BindText(1, "ok"); s.BindInt(1, 1);
  Check("a parameter can be bound twice", ~s.Step() & (conn.err = Db.noError) & (s.Changes() = 1));
  s.Finalize
END TestConversions;

PROCEDURE ShowInt (label: ARRAY OF CHAR; s: Db.Statement; i: INTEGER);
  VAR v: HUGEINT;
BEGIN
  v := s.ColumnInt(i);
  Out.String("  "); Out.String(label); Out.String(": "); Out.Int(v, 0);
  Out.String(" err="); Out.Int(conn.err, 0); Out.Ln
END ShowInt;

PROCEDURE TestReading;
  VAR s: Db.Statement; r: LONGREAL; b: ARRAY 8 OF CHAR; n: LONGINT; i: INTEGER;
BEGIN
  Heading("Values read");
  Prepare("SELECT 9007199254740993.99, -0.99, 9223372036854775808., 2.5e0, TRUE, '12', 'abc', CAST(X'3531' AS BLOB), DATE '2026-10-28', CAST(NULL AS INTEGER), CAST(NULL AS DOUBLE PRECISION), -1e300, TIME '10:20:30', INTERVAL '3' DAY", s);
  IF ~s.Step() THEN Check("step", FALSE); s.Finalize; RETURN END;
  Out.String("  types:");
  FOR i := 0 TO s.ColumnCount() - 1 DO Out.Char(" "); Out.Int(s.ColumnType(i), 0) END;
  Out.Ln;
  ShowInt("a NUMERIC beyond 2^53 as an integer", s, 0);
  ShowInt("-0.99", s, 1);
  ShowInt("2^63 in a NUMERIC", s, 2);
  ShowInt("2.5e0", s, 3);
  ShowInt("TRUE", s, 4);
  ShowInt("'12'", s, 5);
  ShowInt("'abc'", s, 6);
  ShowInt("a BLOB", s, 7);
  ShowInt("a DATE", s, 8);
  ShowInt("NULL", s, 9);
  ShowInt("-1e300", s, 11);
  ShowInt("column 14 of 14", s, 14);
  r := s.ColumnReal(1);
  Check("-0.99 as a real", (r = -0.99D0) & (conn.err = Db.noError));
  r := s.ColumnReal(2);
  Check("2^63 as a real", (r = 9223372036854775808.0D0) & (conn.err = Db.noError));
  r := s.ColumnReal(7);
  Check("a BLOB is not a number", (r = 0) & (conn.err = Db.errRange));
  r := s.ColumnReal(10);
  Check("NULL as a real", (r = 0) & (conn.err = Db.noError));
  n := s.ColumnBlob(4, b);
  Check("TRUE as a BLOB is '1'", (n = 1) & (b[0] = "1"));
  s.Finalize;
  ShowInt("a finalized statement", s, 0)
END TestReading;

PROCEDURE ShowDateTime (label: ARRAY OF CHAR; s: Db.Statement; i: INTEGER);
(* Print column i as ColumnText and ColumnDateTime read it. *)
  VAR d: Db.DateTime; text: ARRAY 64 OF CHAR;
BEGIN
  s.ColumnText(i, text);
  Out.String("  "); Out.String(label); Out.String(": ["); Out.String(text); Out.String("] ");
  s.ColumnDateTime(i, d);
  Out.Int(d.year, 0); Out.Char("/"); Out.Int(d.month, 0); Out.Char("/"); Out.Int(d.day, 0);
  Out.Char(" "); Out.Int(d.hour, 0); Out.Char(":"); Out.Int(d.minute, 0); Out.Char(":");
  Out.Int(d.second, 0); Out.Char("."); Out.Int(d.microsecond, 0);
  Out.String(" err="); Out.Int(conn.err, 0); Out.Ln
END ShowDateTime;

PROCEDURE TestZones;
  VAR s: Db.Statement; d: Db.DateTime;
BEGIN
  Heading("Dates and times");
  d.year := 2026; d.month := 10; d.day := 28; d.hour := 14; d.minute := 30; d.second := 5; d.microsecond := 100;
  Prepare("UPDATE types SET tz = ?, ts = ?, d = ?, tm = TIME '10:20:30'", s);
  s.BindDateTime(1, d); s.BindDateTime(2, d); s.BindDate(3, d);
  Check("bound", ~s.Step() & (conn.err = Db.noError));
  s.Finalize;
  Prepare("SELECT tz, ts, d, tm, CAST(NULL AS DATE), CAST(tz AS TIMESTAMP), txt FROM types", s);
  Check("step", s.Step());
  ShowDateTime("TIMESTAMP WITH TIME ZONE", s, 0);
  ShowDateTime("TIMESTAMP", s, 1);
  ShowDateTime("DATE", s, 2);
  ShowDateTime("TIME", s, 3);
  ShowDateTime("NULL", s, 4);
  ShowDateTime("cast to a TIMESTAMP, by the session's zone", s, 5);
  ShowDateTime("text", s, 6);
  ShowDateTime("no such column", s, 7);
  s.Reset;
  Setup("SET TIME ZONE INTERVAL '-5:00' HOUR TO MINUTE");
  Check("step in another zone", s.Step());
  ShowDateTime("still read in UTC", s, 0);
  s.Finalize;
  Setup("SET TIME ZONE INTERVAL '0:00' HOUR TO MINUTE");
  ShowDateTime("a finalized statement", s, 0)
END TestZones;


(* ---- Running ---- *)

PROCEDURE TestRunning;
  VAR s, q: Db.Statement; ok: BOOLEAN;
BEGIN
  Heading("Running");
  Prepare("INSERT INTO runs (id, note) VALUES (:id, :note)", s);
  s.BindIntByName("id", 1);
  Check("a parameter never bound is NULL", ~s.Step() & (conn.err = Db.noError));
  s.BindIntByName("id", 2);   (* without Reset *)
  Check("bound and stepped again without Reset", ~s.Step() & (conn.err = Db.noError) & (Rows(conn) = 2));
  s.Finalize;
  Prepare("SELECT COUNT(*) FROM runs WHERE note IS NULL", s);
  Check("both are NULL", s.Step() & (s.ColumnInt(0) = 2));
  s.Finalize;

  Prepare("INSERT INTO runs (id) VALUES (3) RETURNING id", s);
  Check("RETURNING, on its row", s.Step() & (s.ColumnInt(0) = 3));
  Check("is committed already", Rows(other) = 3);
  s.Finalize;

  Check("begin", conn.Begin());
  Setup("CREATE TABLE later (id INTEGER)");
  Check("a new table can be used at once", conn.Exec("INSERT INTO later VALUES (1)"));
  Prepare("SELECT id FROM runs ORDER BY id", q);
  ok := q.Step();
  Check("commit with rows pending", ok & conn.Commit());
  Check("the statement goes on", q.Step() & (q.ColumnInt(0) = 2));
  q.Reset;
  Check("begin", conn.Begin());
  ok := q.Step() & conn.Exec("DELETE FROM runs WHERE id = 3");
  Check("rollback with rows pending", ok & conn.Rollback());
  Check("the statement goes on", q.Step() & (q.ColumnInt(0) = 2));
  q.Finalize;
  Check("nothing was deleted", Rows(conn) = 3);
  Check("commit without a transaction fails", ~conn.Commit() & (conn.err = Db.errSql));

  (* another connection that commits in between is a conflict *)
  ok := conn.Begin() & (Rows(conn) = 3) & other.Exec("INSERT INTO runs (id) VALUES (4)");
  Check("a write after another's is refused", ok & ~conn.Exec("DELETE FROM runs") & (conn.err = Db.errSql));
  Check("rollback", conn.Rollback());
  Check("start as a writer", conn.Exec("START TRANSACTION READ WRITE") & (Rows(conn) = 4)
    & conn.Exec("DELETE FROM runs WHERE id = 4") & conn.Commit());
  Check("the other sees it", Rows(other) = 3)
END TestRunning;


(* ---- A full disk ---- *)

PROCEDURE Fill (megabytes: HUGEINT): BOOLEAN;
(* Insert rows of about so many megabytes. *)
  VAR s: Db.Statement; blob: POINTER TO ARRAY OF CHAR; i: LONGINT; k: HUGEINT; ok: BOOLEAN;
BEGIN
  NEW(blob, 32768);
  FOR i := 0 TO LEN(blob^) - 1 DO blob[i] := "x" END;
  Prepare("INSERT INTO runs (id, data) VALUES (?, ?)", s);
  ok := TRUE; k := 0;
  WHILE ok & (k < megabytes * 32) DO
    s.BindInt(1, 1000 + k); s.BindBlob(2, blob^, LEN(blob^));
    ok := ~s.Step() & (conn.err = Db.noError);
    INC(k)
  END;
  s.Finalize;
  RETURN ok
END Fill;

PROCEDURE ShowCommit (label: ARRAY OF CHAR; result, message: BOOLEAN);
(* Print Commit's result, and conn.msg if message. *)
BEGIN
  Out.String(label); Out.String(": ");
  IF result THEN Out.String("TRUE") ELSE Out.String("FALSE") END;
  Out.String(" err="); Out.Int(conn.err, 0);
  IF message THEN Out.String(" "); Out.String(conn.msg) END;
  Out.Ln
END ShowCommit;

PROCEDURE TestFullDisk;
(* A limit of 1 MB for each file stands in for a full disk. *)
  VAR old, limit: ARRAY 2 OF SYSTEM.INT64; result: SYSTEM.INT32; action: SYSTEM.ADDRESS;
BEGIN
  Heading("A full disk");
  action := Signal(fileSizeSignal, ignore);   (* so that the write fails instead *)
  result := GetLimit(fileSizeLimit, SYSTEM.ADR(old));
  limit := old; limit[0] := 1000000;
  result := SetLimit(fileSizeLimit, SYSTEM.ADR(limit));
  Check("the limit is set", result = 0);

  (* this much waits in memory until the end *)
  Check("begin and insert 1 MB", conn.Begin() & Fill(1));
  ShowCommit("commit", conn.Commit(), FALSE);
  Check("nothing was saved", Rows(conn) = 3);

  Check("begin and insert 8 MB, which fails", conn.Begin() & ~Fill(8) & (conn.err = Db.errSql));
  Check("the transaction is lost", ~conn.Exec("INSERT INTO runs (id) VALUES (5)") & (conn.err = Db.errSql));
  ShowCommit("commit", conn.Commit(), TRUE);
  Check("nothing was saved", Rows(conn) = 3);

  result := SetLimit(fileSizeLimit, SYSTEM.ADR(old));
  Check("with room again", conn.Begin() & conn.Exec("INSERT INTO runs (id) VALUES (5)") & conn.Commit());
  Check("it saves", Rows(other) = 4);
  Setup("DELETE FROM runs WHERE id = 5")
END TestFullDisk;

PROCEDURE TestClose;
  VAR s1, s2, s3: Db.Statement; again: Db.Connection; ok: BOOLEAN;
BEGIN
  Heading("Close");
  ok := conn.Begin();
  Setup("INSERT INTO runs (id) VALUES (100)");
  Prepare("SELECT id FROM runs", s1); Prepare("SELECT id FROM runs", s2); Prepare("SELECT id FROM runs", s3);
  ok := ok & s1.Step() & s3.Step();
  s2.Finalize;
  conn.Close;
  Check("the open transaction was rolled back", ok & (Rows(other) = 3));
  Check("Step afterwards", ~s1.Step() & (conn.err = Db.errSql));
  s1.Finalize; s3.Finalize;
  Check("Finalize afterwards", s1.ColumnCount() = 0);
  Check("Prepare afterwards", ~conn.Prepare("SELECT id FROM runs", s1) & (conn.err = Db.errSql));
  Check("Commit afterwards", ~conn.Commit() & (conn.err = Db.errSql));
  conn.Close; other.Close;
  Check("open again", Db.Open(url, again) & (Rows(again) = 3));
  again.Close
END TestClose;

BEGIN
  IF Args.argc > 1 THEN Args.Get(1, path) ELSE path := "test.tenon" END;
  Join("tenonsql:", path, "", url);
  IF ~Db.Open(url, conn) OR ~Db.Open(url, other) THEN
    Out.String("cannot open the database: "); Out.String(Db.lastError); Out.Ln; HALT(1)
  END;
  Setup("CREATE TYPE code AS INTEGER");
  Setup("CREATE TABLE types (id INTEGER, small SMALLINT, big BIGINT, num NUMERIC(9, 2), fine NUMERIC(18, 9), wide NUMERIC(38, 2), flt REAL, dbl DOUBLE PRECISION, bool BOOLEAN, txt VARCHAR(10), bin BLOB, d DATE, tm TIME, ts TIMESTAMP, ts0 TIMESTAMP(0), tz TIMESTAMP WITH TIME ZONE, span INTERVAL DAY, own code)");
  Setup("CREATE TABLE runs (id INTEGER PRIMARY KEY, note VARCHAR(20), data BLOB)");
  Setup("INSERT INTO types (id) VALUES (1)");
  TestOpen;
  TestStatements;
  TestConversions;
  TestReading;
  TestZones;
  TestRunning;
  TestFullDisk;
  TestClose
END TestTenonsql.
