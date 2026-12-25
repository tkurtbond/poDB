MODULE TestEmbersql;
(* Tests of what only the EmberSQL driver does, run with the URL of a file
   that does not exist yet:

     TestEmbersql embersql:test.fdb

   They cover the conversions between Db's types and Firebird's strict ones,
   the refusals where a value would be changed, the names of columns and
   parameters, and Close with statements still open.  EmberSQL's messages
   may change, so only the driver's own are printed. *)

IMPORT Db, Out, Args, DbEmbersql;

VAR
  url: ARRAY 256 OF CHAR;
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


(* ---- URLs ---- *)

PROCEDURE NoOpen (url: ARRAY OF CHAR);
(* Open url, which should fail with a message of the driver's own. *)
  VAR c: Db.Connection;
BEGIN
  Out.String(url); Out.String(": ");
  IF Db.Open(url, c) THEN Out.String("FAIL: opened"); c.Close ELSE Out.String(Db.lastError) END;
  Out.Ln
END NoOpen;

PROCEDURE TestUrls;
  VAR c: Db.Connection;
BEGIN
  Heading("URLs");
  NoOpen("embersql:");
  NoOpen("embersql://host/file.fdb");
  NoOpen("embersql://");
  Check("no in-memory database", ~Db.Open("embersql::memory:", c) & (c = NIL) & (Db.lastError # ""));
  Check("no such directory", ~Db.Open("embersql:///nosuch/file.fdb", c) & (Db.lastError # ""))
END TestUrls;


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

  Prepare('SELECT id, id AS mixed_Case, id AS "id", id AS "Mixed" FROM types WHERE id = :id OR id = :other_id', s);
  Out.String("columns:");
  FOR i := 0 TO s.ColumnCount() - 1 DO s.ColumnName(i, name); Out.String(" "); Out.String(name) END;
  Out.Ln;
  Check("found in either case", (s.ColumnIndex("mixed_case") = 1) & (s.ColumnIndex("Id") = 0));
  Check("parameters", (s.ParamIndex("id") = 1) & (s.ParamIndex("other_id") = 2) & (s.ParamIndex("ID") = 0));
  s.Finalize;

  Prepare("EXECUTE BLOCK RETURNS (n INTEGER) AS BEGIN n = 1; WHILE (n < 4) DO BEGIN n = :n + 1; SUSPEND; END END", s);
  i := 0;
  WHILE s.Step() DO INC(i) END;
  Check("a body with semicolons and :n", (i = 3) & (s.ParamIndex("n") = 0) & (conn.err = Db.noError));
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
BEGIN
  Heading("Integers bound");
  Int("small", 32767); Int("small", 32768);
  Int("huge", MAX(HUGEINT)); Int("num", 12); Int("flt", 12); Int("dbl", 12);
  Int("dbl", 9007199254740992); Int("dbl", 9007199254740993); Int("dbl", MAX(HUGEINT)); Int("dbl", MIN(HUGEINT));
  Int("bool", 1); Int("bool", 0); Int("bool", 2);
  Int("txt", -12); Int("clob", 12); Int("bin", 12); Int("d", 12);
  Heading("Real numbers bound");
  Real("dbl", "0.1", 0.1D0); Real("num", "12.1", 12.1D0); Real("num", "12.125", 12.125D0);
  Real("flt", "1e300", 1.0D300); Real("small", "3.0", 3.0D0); Real("small", "2.5", 2.5D0);
  Real("bool", "1.0", 1.0D0); Real("txt", "0.1", 0.1D0); Real("bin", "1.0", 1.0D0);
  Heading("Text bound");
  Text("small", "12"); Text("small", "x"); Text("num", "12.50"); Text("dbl", "1.5e3");
  Text("bool", "TRUE"); Text("bool", "0"); Text("bool", "yes");
  Text("txt", "1234567890"); Text("txt", "12345678901");
  Text("clob", "long text"); Text("bin", "616263");   (* the characters, not hexadecimal *)
  Text("d", "2026-10-28"); Text("d", "2026-10-28 00:00:00"); Text("d", "2026-10-28 14:30:05");
  Text("ts", "2026-10-28"); Text("ts", "2026-10-28 14:30:05"); Text("ts", "2026-10-28 14:30:05.000100");
  Text("ts", "2026-10-28 14:30:05.000150"); Text("ts", "today");
  Text("tz", "2026-10-28"); Text("tz", "2026-10-28 14:30:05"); Text("tz", "2026-10-28 14:30:05.5");
  Text("tz", "2026-10-28 14:30:05 Europe/Paris"); Text("tz", "2026-10-28 14:30:05.5 -05:00");
  Text("tm", "17:30")
END TestConversions;

PROCEDURE ShowInt (label: ARRAY OF CHAR; s: Db.Statement; i: INTEGER);
  VAR v: HUGEINT;
BEGIN
  v := s.ColumnInt(i);
  Out.String("  "); Out.String(label); Out.String(": "); Out.Int(v, 0);
  Out.String(" err="); Out.Int(conn.err, 0); Out.Ln
END ShowInt;

PROCEDURE TestReading;
  VAR s: Db.Statement; r: LONGREAL; b: ARRAY 8 OF CHAR; n: LONGINT;
BEGIN
  Heading("Values read");
  Prepare("SELECT CAST('9007199254740993.99' AS NUMERIC(18, 2)), CAST('-0.99' AS NUMERIC(9, 2)), CAST('9223372036854775808' AS INT128), 2.5e0, TRUE, '12', 'abc', CAST('51' AS BLOB), DATE '2026-10-28', CAST(NULL AS INTEGER) FROM rdb$database", s);
  IF ~s.Step() THEN Check("step", FALSE); s.Finalize; RETURN END;
  ShowInt("a NUMERIC beyond 2^53 as an integer", s, 0);
  ShowInt("-0.99", s, 1);
  ShowInt("2^63 in an INT128", s, 2);
  ShowInt("2.5e0", s, 3);
  ShowInt("TRUE", s, 4);
  ShowInt("'12'", s, 5);
  ShowInt("'abc'", s, 6);
  ShowInt("a BLOB", s, 7);
  ShowInt("a DATE", s, 8);
  ShowInt("NULL", s, 9);
  r := s.ColumnReal(2);
  Check("2^63 as a real", (r = 9223372036854775808.0D0) & (conn.err = Db.noError));
  r := s.ColumnReal(7);
  Check("a BLOB is not a number", (r = 0) & (conn.err = Db.errRange));
  n := s.ColumnBlob(4, b);
  Check("TRUE as a BLOB is '1'", (n = 1) & (b[0] = "1"));
  s.Finalize
END TestReading;

PROCEDURE Utc (label, literal: ARRAY OF CHAR);
(* Print a TIMESTAMP WITH TIME ZONE as ColumnDateTime reads it. *)
  VAR s: Db.Statement; d: Db.DateTime;
BEGIN
  Prepare("SELECT CAST(CAST(? AS VARCHAR(60)) AS TIMESTAMP WITH TIME ZONE) AS t FROM rdb$database", s);
  s.BindText(1, literal);
  Out.String("  "); Out.String(literal); Out.String(label); Out.String(": ");
  IF s.Step() THEN
    s.ColumnDateTimeByName("t", d);
    Out.Int(d.year, 0); Out.Char("/"); Out.Int(d.month, 0); Out.Char("/"); Out.Int(d.day, 0);
    Out.Char(" "); Out.Int(d.hour, 0); Out.Char(":"); Out.Int(d.minute, 0); Out.Char(":");
    Out.Int(d.second, 0); Out.Char("."); Out.Int(d.microsecond, 0)
  END;
  Out.String(" err="); Out.Int(conn.err, 0); Out.Ln;
  s.Finalize
END Utc;

PROCEDURE TestZones;
  VAR s: Db.Statement; d, back: Db.DateTime;
BEGIN
  Heading("Time stamps with a time zone, read in UTC");
  Utc("", "2026-12-24 10:00:00.1234 Europe/Paris");
  Utc("", "2026-07-24 10:00:00 Europe/Paris");
  Utc(", the year before", "2026-01-01 00:30:00 +05:30");
  Utc(", a leap day", "2024-02-28 23:30:00 -01:00");
  Utc(", no leap day", "2100-03-01 00:30:00 +01:00");
  Utc(", the year after", "2026-12-31 23:30:00 -01:00");
  Utc(", out of range", "9999-12-31 23:30:00 -01:00");
  d.year := 2026; d.month := 10; d.day := 28; d.hour := 14; d.minute := 30; d.second := 5; d.microsecond := 100;
  Prepare("UPDATE types SET tz = ?", s);
  s.BindDateTime(1, d);
  Check("BindDateTime", ~s.Step() & (conn.err = Db.noError));
  s.Finalize;
  Prepare("SELECT tz FROM types", s);
  Check("the same comes back", s.Step());
  s.ColumnDateTime(0, back);
  Check("in UTC", (back.hour = 14) & (back.minute = 30) & (back.microsecond = 100));
  s.Finalize;
  Setup("UPDATE types SET tz = NULL");
  Prepare("SELECT tz FROM types", s);
  Check("NULL", s.Step());
  s.ColumnDateTime(0, back);
  Check("reads as 0", (back.year = 0) & (back.hour = 0) & (conn.err = Db.noError));
  s.ColumnDateTime(1, back);
  Check("no such column", conn.err = Db.errRange);
  s.Finalize;
  s.ColumnDateTime(0, back);
  Check("a finalized statement", conn.err = Db.errSql)
END TestZones;


(* ---- Running ---- *)

PROCEDURE Rows (c: Db.Connection): HUGEINT;
(* the number of rows in the table runs, as c sees it *)
  VAR s: Db.Statement; n: HUGEINT;
BEGIN
  n := -1;
  IF c.Prepare("SELECT COUNT(*) FROM runs", s) THEN
    IF s.Step() THEN n := s.ColumnInt(0) END;
    s.Finalize
  END;
  RETURN n
END Rows;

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
  s.Finalize;
  Check("Finalize commits it", (conn.err = Db.noError) & (Rows(other) = 3));

  Check("begin", conn.Begin());
  Setup("CREATE TABLE later (id INTEGER)");
  Check("a new table cannot be used yet", ~conn.Exec("INSERT INTO later VALUES (1)") & (conn.err = Db.errSql));
  Prepare("SELECT id FROM runs ORDER BY id", q);
  ok := q.Step();
  Check("commit with rows pending is refused", ~conn.Commit() & (conn.err = Db.errSql));
  Check("and the statement goes on", q.Step() & (q.ColumnInt(0) = 2));
  q.Reset;
  Check("commit after Reset", conn.Commit());
  Check("now it can be used", conn.Exec("INSERT INTO later VALUES (1)"));
  Check("begin", conn.Begin());
  ok := q.Step();
  Check("rollback with rows pending", ok & conn.Rollback());
  Check("ends the statement with an error", ~q.Step() & (conn.err = Db.errSql));
  Check("then it runs again", q.Step() & (q.ColumnInt(0) = 1));
  q.Finalize;

  Check("begin read only read committed", conn.Exec("BEGIN READ ONLY READ COMMITTED"));
  ok := (Rows(conn) = 3) & other.Exec("INSERT INTO runs (id) VALUES (4)") & (Rows(conn) = 4);
  Check("sees what another connection commits", ok);
  Check("but cannot write", ~conn.Exec("DELETE FROM runs") & (conn.err = Db.errSql));
  Check("commit", conn.Commit());
  Setup("DELETE FROM runs WHERE id = 4")
END TestRunning;

PROCEDURE TestClose;
  VAR s1, s2, s3: Db.Statement; ok: BOOLEAN;
BEGIN
  Heading("Close");
  ok := conn.Begin();
  Setup("INSERT INTO runs (id) VALUES (100)");
  Prepare("SELECT id FROM runs", s1);
  Prepare("SELECT id FROM runs", s2);
  Prepare("SELECT id FROM runs", s3);
  ok := s1.Step() & s3.Step();
  s2.Finalize;
  conn.Close;
  Check("the open transaction was rolled back", ok & (Rows(other) = 3));
  Check("Step afterwards", ~s1.Step() & (conn.err = Db.errSql));
  s1.Finalize; s3.Finalize;
  Check("Finalize afterwards", s1.ColumnCount() = 0);
  Check("Prepare afterwards", ~conn.Prepare("SELECT id FROM runs", s1) & (conn.err = Db.errSql));
  conn.Close;
  (* dropping a table fails while any connection has a statement that uses it *)
  Check("nothing still holds the table", other.Exec("DROP TABLE runs"));
  other.Close
END TestClose;

BEGIN
  IF Args.argc > 1 THEN Args.Get(1, url) ELSE url := "embersql:test.fdb" END;
  IF ~Db.Open(url, conn) OR ~Db.Open(url, other) THEN
    Out.String("cannot open the database: "); Out.String(Db.lastError); Out.Ln; HALT(1)
  END;
  Setup("CREATE TABLE types (id INTEGER, small SMALLINT, huge INT128, num NUMERIC(9, 2), flt DECFLOAT(34), dbl DOUBLE PRECISION, bool BOOLEAN, txt VARCHAR(10), clob BLOB SUB_TYPE TEXT, bin BLOB, d DATE, tm TIME, ts TIMESTAMP, tz TIMESTAMP WITH TIME ZONE)");
  Setup("CREATE TABLE runs (id INTEGER PRIMARY KEY, note VARCHAR(20))");
  Setup("INSERT INTO types (id) VALUES (1)");
  TestUrls;
  TestStatements;
  TestConversions;
  TestReading;
  TestZones;
  TestRunning;
  TestClose
END TestEmbersql.
