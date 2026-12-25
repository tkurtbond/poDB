MODULE DbDuckdb;
(* The DuckDB driver for Db.  Importing this module registers it under the
   scheme "duckdb", so Db.Open accepts URLs of these forms:

     duckdb:demo.duckdb          the file demo.duckdb, relative to the current directory
     duckdb:///abs/file.duckdb   the file /abs/file.duckdb
     duckdb::memory:             a new in-memory database
     duckdb:///:memory:          the same

   The database file is created if it does not exist.  Connections that one
   program opens to the same file share it; another process cannot open it
   meanwhile.  DbDuckdb.c does most of the work, since DuckDB's results
   come as chunks of typed columns.

   The first Step runs the whole statement, and its result is held in memory
   until the last row, Reset or Finalize, so other statements can run
   meanwhile.  A parameter that is never bound is NULL.  DuckDB converts a
   bound value to the parameter's type when the statement runs, so a value
   that does not suit it fails in Step.

   ColumnType gives typeInt for the integer types and BOOLEAN (which reads
   as 1 or 0), typeReal for FLOAT, DOUBLE and DECIMAL, typeBlob for BLOB, and
   typeText for every other.  Reading a list, a struct or another nested
   value sets errSql; convert it in the SQL, with CAST(... AS VARCHAR).

   The driver sets the session's TimeZone to UTC, so that a TIMESTAMPTZ
   reads in UTC and a time stamp bound to one is taken as UTC. *)

IMPORT SYSTEM, Db;

CONST
  (* duckdb.h: types *)
  booleanType = 1;
  ubigintType = 9;      (* the last of the integer types that start at 2 *)
  floatType = 10;
  doubleType = 11;
  hugeintType = 16;
  blobType = 18;
  decimalType = 19;
  uhugeintType = 32;

TYPE
  Statement = POINTER TO StatementDesc;

  Connection = POINTER TO ConnectionDesc;
  ConnectionDesc = RECORD (Db.ConnectionDesc)
    db: SYSTEM.ADDRESS;     (* duckdb_database, or 0 once closed *)
    duck: SYSTEM.ADDRESS;   (* duckdb_connection *)
    statements: Statement;  (* those not finalized, which Close must finalize *)
    changes: HUGEINT        (* the Changes of the last statement to finish *)
  END;

  StatementDesc = RECORD (Db.StatementDesc)
    stmt: SYSTEM.ADDRESS;       (* duckdb_prepared_statement, or 0 once finalized *)
    run: SYSTEM.ADDRESS;        (* the Run in progress (DbDuckdb.c), or 0 *)
    previous, next: Statement;  (* in the connection's list *)
    columns: INTEGER;
    onRow: BOOLEAN;             (* the last Step returned a row *)
    changes: HUGEINT            (* the rows this run changed, once it is done *)
  END;

  Driver = POINTER TO DriverDesc;
  DriverDesc = RECORD (Db.DriverDesc) END;

  Text = POINTER TO ARRAY OF CHAR;

VAR
  driver: Driver;


(* ---- libduckdb ---- *)

PROCEDURE ["C", "duckdb_destroy_prepare"] DestroyStatement (stmt: SYSTEM.ADDRESS);
PROCEDURE ["C", "duckdb_nparams"] ParameterCount (stmt: SYSTEM.ADDRESS): SYSTEM.INT64;
PROCEDURE ["C", "duckdb_param_type"] ParameterType (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "duckdb_bind_null"] BindNullValue (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "duckdb_bind_int64"] BindInt64 (stmt: SYSTEM.ADDRESS;
    i, v: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "duckdb_bind_double"] BindDouble (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT64; v: LONGREAL): SYSTEM.INT32;
PROCEDURE ["C", "duckdb_bind_varchar_length"] BindTextValue (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT64; text: SYSTEM.ADDRESS; bytes: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "duckdb_bind_blob"] BindBlobValue (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT64; blob: SYSTEM.ADDRESS; bytes: SYSTEM.INT64): SYSTEM.INT32;

(* DbDuckdb.c *)
PROCEDURE ["C", "podb_duck_open"] OpenDatabase (path, db, conn, message,
    size: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_close"] CloseDatabase (db, conn: SYSTEM.ADDRESS);
PROCEDURE ["C", "podb_duck_aborted"] Aborted (conn: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_prepare"] PrepareStatement (conn, sql, stmt, message,
    size: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_column_count"] ColumnCountOf (stmt: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_column_name"] ColumnNameOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; out, size: SYSTEM.ADDRESS);
PROCEDURE ["C", "podb_duck_run"] StartRun (stmt, message, size: SYSTEM.ADDRESS): SYSTEM.ADDRESS;
PROCEDURE ["C", "podb_duck_step"] StepRun (run, message, size: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_changes"] ChangesOf (run: SYSTEM.ADDRESS): SYSTEM.INT64;
PROCEDURE ["C", "podb_duck_end"] EndRun (run: SYSTEM.ADDRESS);
PROCEDURE ["C", "podb_duck_type"] TypeOf (run: SYSTEM.ADDRESS; i: SYSTEM.INT32): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_text"] TextOf (run: SYSTEM.ADDRESS; i: SYSTEM.INT32;
    p, n: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_int"] IntOf (run: SYSTEM.ADDRESS; i: SYSTEM.INT32;
    v: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_duck_real"] RealOf (run: SYSTEM.ADDRESS; i: SYSTEM.INT32;
    v: SYSTEM.ADDRESS): SYSTEM.INT32;


(* ---- Helpers ---- *)

PROCEDURE ToInteger (n: SYSTEM.INT32): INTEGER;
(* n as an INTEGER.  INT32 is narrower than LONGINT under -O2 and as wide
   under -OC, and SHORT(LONGINT) is INTEGER under both. *)
  VAR wide: LONGINT;
BEGIN
  wide := n;
  RETURN SHORT(wide)
END ToInteger;


(* ---- Driver ---- *)

PROCEDURE (d: Driver) Open* (url: ARRAY OF CHAR): Db.Connection;
(* Open or create the database that url names; see the module's comment. *)
  VAR c: Connection; path: Text; i, k: LONGINT;
BEGIN
  i := 0;
  WHILE url[i] # ":" DO INC(i) END;   (* Db.Open found the colon *)
  INC(i);
  IF (i + 1 < LEN(url)) & (url[i] = "/") & (url[i + 1] = "/") THEN
    INC(i, 2);
    IF (i >= LEN(url)) OR (url[i] # "/") THEN
      Db.lastError := "DbDuckdb: a duckdb: URL takes no host; use duckdb:///path for an absolute path";
      RETURN NIL
    END;
    IF (i + 1 < LEN(url)) & (url[i + 1] = ":") THEN INC(i) END   (* duckdb:///:memory: *)
  END;
  IF (i >= LEN(url)) OR (url[i] = 0X) THEN
    Db.lastError := "DbDuckdb: the URL names no database file";
    RETURN NIL
  END;
  NEW(path, LEN(url) + 1);
  k := 0;
  WHILE (i < LEN(url)) & (url[i] # 0X) DO path[k] := url[i]; INC(k); INC(i) END;
  path[k] := 0X;

  NEW(c); c.err := Db.noError; c.msg[0] := 0X; c.changes := 0; c.statements := NIL;
  IF OpenDatabase(SYSTEM.ADR(path[0]), SYSTEM.ADR(c.db), SYSTEM.ADR(c.duck),
      SYSTEM.ADR(Db.lastError), LEN(Db.lastError)) = 0 THEN
    RETURN NIL
  END;
  RETURN c
END Open;


(* ---- Connection ---- *)

PROCEDURE StopRun (s: Statement);
(* Free the result of s's run, if there is one. *)
BEGIN
  s.onRow := FALSE;
  IF s.run # 0 THEN EndRun(s.run); s.run := 0 END
END StopRun;

PROCEDURE Release (s: Statement);
(* Free what s holds in DuckDB. *)
BEGIN
  StopRun(s);
  DestroyStatement(SYSTEM.ADR(s.stmt)); s.stmt := 0
END Release;

PROCEDURE (c: Connection) Close* ;
(* Close the connection, after finalizing its statements.  A transaction
   still open is rolled back.  It leaves c.err as it is. *)
  VAR s: Statement;
BEGIN
  IF c.db # 0 THEN
    s := c.statements;
    WHILE s # NIL DO Release(s); s := s.next END;
    c.statements := NIL;
    CloseDatabase(SYSTEM.ADR(c.db), SYSTEM.ADR(c.duck));
    c.duck := 0; c.db := 0
  END
END Close;

PROCEDURE (c: Connection) Prepare* (sql: ARRAY OF CHAR; VAR s: Db.Statement): BOOLEAN;
(* Translate sql's placeholders to $1, $2 ..., prepare it, and give each
   parameter the value NULL. *)
  VAR st: Statement; translated: Text; msg: Db.Message; i, result: SYSTEM.INT32;
BEGIN
  c.err := Db.noError;
  s := NIL;
  IF c.db = 0 THEN Db.SetError(c, Db.errSql, "DbDuckdb: the connection is closed"); RETURN FALSE END;
  NEW(st);
  (* ":a" can become "$10", and each of at most 64 "?"s "$64" *)
  NEW(translated, LEN(sql) + LEN(sql) DIV 2 + 130);
  IF ~Db.Translate(sql, "$", translated^, st.params) THEN
    Db.SetError(c, Db.errSql,
      "DbDuckdb: placeholders mix ? and :name, number over 64, or have a name over 31 characters");
    RETURN FALSE
  END;
  IF PrepareStatement(c.duck, SYSTEM.ADR(translated[0]), SYSTEM.ADR(st.stmt),
      SYSTEM.ADR(msg), LEN(msg)) = 0 THEN
    Db.SetError(c, Db.errSql, msg);
    RETURN FALSE
  END;
  IF ParameterCount(st.stmt) # st.params.n THEN
    DestroyStatement(SYSTEM.ADR(st.stmt));
    Db.SetError(c, Db.errSql, "DbDuckdb: the statement has placeholders that Db does not translate");
    RETURN FALSE
  END;
  FOR i := 1 TO st.params.n DO result := BindNullValue(st.stmt, i) END;
  st.conn := c; st.run := 0; st.onRow := FALSE; st.changes := 0;
  st.columns := ToInteger(ColumnCountOf(st.stmt));
  st.previous := NIL; st.next := c.statements;
  IF st.next # NIL THEN st.next.previous := st END;
  c.statements := st;
  s := st;
  RETURN TRUE
END Prepare;

PROCEDURE (c: Connection) Commit* (): BOOLEAN;
(* Commit the transaction.  After a statement in it has failed, DuckDB
   answers COMMIT with success but rolls everything back, so then this rolls
   it back and reports errSql. *)
BEGIN
  IF (c.db # 0) & (Aborted(c.duck) # 0) THEN
    IF c.Exec("ROLLBACK") THEN END;
    Db.SetError(c, Db.errSql, "DbDuckdb: rolled back, not committed, because a statement in the transaction failed");
    RETURN FALSE
  END;
  RETURN c.Exec("COMMIT")
END Commit;

PROCEDURE (c: Connection) Changes* (): HUGEINT;
(* The rows changed by the last statement whose Step returned FALSE at the
   end of its run; 0 if that run failed. *)
BEGIN
  c.err := Db.noError;
  RETURN c.changes
END Changes;


(* ---- Statement: binding ---- *)

PROCEDURE Live (s: Statement): BOOLEAN;
(* Clear s.conn's error; FALSE, with an error, if s is finalized. *)
BEGIN
  s.conn.err := Db.noError;
  IF s.stmt = 0 THEN Db.SetError(s.conn, Db.errSql, "DbDuckdb: the statement is finalized") END;
  RETURN s.stmt # 0
END Live;

PROCEDURE Bindable (s: Statement; i: INTEGER): BOOLEAN;
(* Clear s.conn's error; FALSE, with an error, unless s has a parameter i. *)
BEGIN
  IF ~Live(s) THEN RETURN FALSE
  ELSIF (i < 1) OR (i > s.params.n) THEN
    Db.SetBindError(s, Db.errRange, "DbDuckdb: no such parameter"); RETURN FALSE
  END;
  RETURN TRUE
END Bindable;

PROCEDURE CheckBind (s: Statement; result: SYSTEM.INT32; msg: ARRAY OF CHAR);
(* Report a bind that DuckDB refused, for which it has no message. *)
BEGIN
  IF result # 0 THEN Db.SetBindError(s, Db.errSql, msg) END
END CheckBind;

PROCEDURE (s: Statement) BindNull* (i: INTEGER);
(* Bind NULL to parameter i (1-based). *)
BEGIN
  IF Bindable(s, i) THEN CheckBind(s, BindNullValue(s.stmt, i), "DbDuckdb: cannot bind NULL") END
END BindNull;

PROCEDURE (s: Statement) BindInt* (i: INTEGER; v: HUGEINT);
(* Bind the integer v to parameter i (1-based). *)
BEGIN
  IF Bindable(s, i) THEN CheckBind(s, BindInt64(s.stmt, i, v), "DbDuckdb: cannot bind the integer") END
END BindInt;

PROCEDURE (s: Statement) BindReal* (i: INTEGER; v: LONGREAL);
(* Bind the real number v to parameter i (1-based). *)
BEGIN
  IF Bindable(s, i) THEN CheckBind(s, BindDouble(s.stmt, i, v), "DbDuckdb: cannot bind the number") END
END BindReal;

PROCEDURE (s: Statement) BindText* (i: INTEGER; v: ARRAY OF CHAR);
(* Bind the text v, up to its 0X, to parameter i (1-based).  It must be
   UTF-8, except for a BLOB, which gets v's characters as its bytes. *)
  VAR n: LONGINT;
BEGIN
  IF Bindable(s, i) THEN
    n := 0;
    WHILE (n < LEN(v)) & (v[n] # 0X) DO INC(n) END;
    IF ParameterType(s.stmt, i) = blobType THEN
      CheckBind(s, BindBlobValue(s.stmt, i, SYSTEM.ADR(v), n), "DbDuckdb: cannot bind the text")
    ELSE
      CheckBind(s, BindTextValue(s.stmt, i, SYSTEM.ADR(v), n), "DbDuckdb: the text is not valid UTF-8")
    END
  END
END BindText;

PROCEDURE (s: Statement) BindBlob* (i: INTEGER; VAR v: ARRAY OF CHAR; n: LONGINT);
(* Bind v[0] .. v[n-1] as a BLOB to parameter i (1-based). *)
BEGIN
  IF Bindable(s, i) THEN
    IF (n < 0) OR (n > LEN(v)) THEN
      Db.SetBindError(s, Db.errRange, "DbDuckdb: BindBlob's length is outside the array")
    ELSE CheckBind(s, BindBlobValue(s.stmt, i, SYSTEM.ADR(v), n), "DbDuckdb: cannot bind the BLOB")
    END
  END
END BindBlob;


(* ---- Statement: stepping ---- *)

PROCEDURE (s: Statement) Step* (): BOOLEAN;
(* Advance to the next row: TRUE if there is one, FALSE when the statement
   is done or has failed (then s.conn.err says which).  The first Step runs
   the statement, and so does one after the end.  If a bind failed, it runs
   nothing and reports that. *)
  VAR c: Connection; result: SYSTEM.INT32; msg: Db.Message;
BEGIN
  s.onRow := FALSE;
  IF ~Live(s) THEN RETURN FALSE END;
  c := s.conn(Connection);
  IF Db.BindFailed(s) THEN
    StopRun(s); s.changes := 0; c.changes := 0;
    RETURN FALSE
  END;
  IF s.run = 0 THEN
    s.changes := 0;
    s.run := StartRun(s.stmt, SYSTEM.ADR(msg), LEN(msg));
    IF s.run = 0 THEN c.changes := 0; Db.SetError(c, Db.errSql, msg); RETURN FALSE END
  END;
  result := StepRun(s.run, SYSTEM.ADR(msg), LEN(msg));
  IF result = 1 THEN s.onRow := TRUE
  ELSE
    IF result = 0 THEN s.changes := ChangesOf(s.run) ELSE Db.SetError(c, Db.errSql, msg) END;
    c.changes := s.changes;
    StopRun(s)
  END;
  RETURN s.onRow
END Step;

PROCEDURE (s: Statement) Reset* ;
(* Rewind the statement so it can be stepped again.  Its parameters keep
   their values until they are bound again. *)
BEGIN
  s.changes := 0; s.onRow := FALSE;
  IF Live(s) THEN Db.ResetBindError(s); StopRun(s) END
END Reset;

PROCEDURE (s: Statement) Finalize* ;
(* Free the statement.  Finalizing it again does nothing.  It leaves
   s.conn.err as it is, so a failed Step is still reported after it. *)
  VAR c: Connection;
BEGIN
  IF s.stmt # 0 THEN
    Release(s);
    c := s.conn(Connection);
    IF s.previous = NIL THEN c.statements := s.next ELSE s.previous.next := s.next END;
    IF s.next # NIL THEN s.next.previous := s.previous END;
    s.previous := NIL; s.next := NIL
  END
END Finalize;

PROCEDURE (s: Statement) Changes* (): HUGEINT;
(* The rows the statement's last run inserted, updated or deleted, once Step
   has returned FALSE. *)
BEGIN
  RETURN s.changes
END Changes;


(* ---- Statement: reading columns ---- *)

PROCEDURE HasValue (s: Statement; i: INTEGER): BOOLEAN;
(* Clear s.conn's error; TRUE if column i of the current row is not NULL.
   FALSE, with errRange, if s is not on a row that has a column i. *)
BEGIN
  IF ~Live(s) THEN RETURN FALSE
  ELSIF ~s.onRow THEN Db.SetError(s.conn, Db.errRange, "DbDuckdb: no current row"); RETURN FALSE
  ELSIF (i < 0) OR (i >= s.columns) THEN
    Db.SetError(s.conn, Db.errRange, "DbDuckdb: no such column"); RETURN FALSE
  END;
  RETURN TypeOf(s.run, i) # 0
END HasValue;

PROCEDURE ValueOf (s: Statement; i: INTEGER; VAR p, n: SYSTEM.ADDRESS): BOOLEAN;
(* Set p and n to the address and length of column i's text, or a BLOB's
   bytes.  FALSE if it is NULL or, with an error, cannot be read. *)
BEGIN
  IF ~HasValue(s, i) THEN RETURN FALSE
  ELSIF TextOf(s.run, i, SYSTEM.ADR(p), SYSTEM.ADR(n)) = 0 THEN
    Db.SetError(s.conn, Db.errSql, "DbDuckdb: cannot read a value of this type; use CAST(... AS VARCHAR) in the SQL");
    RETURN FALSE
  END;
  RETURN TRUE
END ValueOf;

PROCEDURE (s: Statement) ColumnCount* (): INTEGER;
(* Number of columns in the statement's result. *)
BEGIN
  IF ~Live(s) THEN RETURN 0 END;
  RETURN s.columns
END ColumnCount;

PROCEDURE (s: Statement) ColumnName* (i: INTEGER; VAR out: ARRAY OF CHAR);
(* Name of result column i (0-based), truncated to fit out. *)
BEGIN
  out[0] := 0X;
  IF Live(s) THEN
    IF (i >= 0) & (i < s.columns) THEN ColumnNameOf(s.stmt, i, SYSTEM.ADR(out[0]), LEN(out))
    ELSE Db.SetError(s.conn, Db.errRange, "DbDuckdb: no such column")
    END
  END
END ColumnName;

PROCEDURE (s: Statement) ColumnType* (i: INTEGER): INTEGER;
(* The type of column i, or Db.typeNull if its value in the current row is
   NULL. *)
  VAR type: SYSTEM.INT32;
BEGIN
  IF ~HasValue(s, i) THEN RETURN Db.typeNull END;
  type := TypeOf(s.run, i);
  IF (type >= booleanType) & (type <= ubigintType) OR (type = hugeintType) OR (type = uhugeintType) THEN
    RETURN Db.typeInt
  ELSIF (type = floatType) OR (type = doubleType) OR (type = decimalType) THEN RETURN Db.typeReal
  ELSIF type = blobType THEN RETURN Db.typeBlob
  ELSE RETURN Db.typeText
  END
END ColumnType;

PROCEDURE (s: Statement) ColumnInt* (i: INTEGER): HUGEINT;
(* Column i's value as an integer; 0 for NULL.  A real number is truncated
   toward zero.  A value that is not a number, or is outside HUGEINT's
   range, gives 0 and errRange. *)
  VAR v: HUGEINT;
BEGIN
  v := 0;
  IF HasValue(s, i) & (IntOf(s.run, i, SYSTEM.ADR(v)) = 0) THEN
    Db.SetError(s.conn, Db.errRange, "DbDuckdb: the value is not an integer")
  END;
  RETURN v
END ColumnInt;

PROCEDURE (s: Statement) ColumnReal* (i: INTEGER): LONGREAL;
(* Column i's value as a real number; 0 for NULL.  A value that is not a
   number gives 0 and errRange. *)
  VAR v: LONGREAL;
BEGIN
  v := 0;
  IF HasValue(s, i) & (RealOf(s.run, i, SYSTEM.ADR(v)) = 0) THEN
    Db.SetError(s.conn, Db.errRange, "DbDuckdb: the value is not a number")
  END;
  RETURN v
END ColumnReal;

PROCEDURE (s: Statement) ColumnText* (i: INTEGER; VAR out: ARRAY OF CHAR);
(* Column i's value as text, truncated to fit out; "" for NULL.  A BLOB
   gives its bytes up to the first 0X. *)
  VAR p, n: SYSTEM.ADDRESS;
BEGIN
  out[0] := 0X;
  IF ValueOf(s, i, p, n) THEN   (* the text need not end with 0X *)
    IF n > LEN(out) - 1 THEN n := SYSTEM.VAL(SYSTEM.ADDRESS, LEN(out) - 1) END;
    IF n > 0 THEN SYSTEM.MOVE(p, SYSTEM.ADR(out[0]), n) END;
    out[n] := 0X
  END
END ColumnText;

PROCEDURE (s: Statement) ColumnBlob* (i: INTEGER; VAR out: ARRAY OF CHAR): LONGINT;
(* Copy as many of column i's bytes as fit into out and return its whole
   length; 0 for NULL.  A value that is not a BLOB gives the bytes of its
   text. *)
  VAR p, bytes: SYSTEM.ADDRESS; length, n: LONGINT;
BEGIN
  IF ~ValueOf(s, i, p, bytes) THEN RETURN 0 END;
  length := SYSTEM.VAL(LONGINT, bytes);   (* DuckDB's values are under 4 GB *)
  IF length < 0 THEN Db.SetError(s.conn, Db.errRange, "DbDuckdb: the value is too long"); RETURN 0 END;
  n := length;
  IF n > LEN(out) THEN n := LEN(out) END;
  IF n > 0 THEN SYSTEM.MOVE(p, SYSTEM.ADR(out[0]), n) END;
  RETURN length
END ColumnBlob;


BEGIN
  NEW(driver);
  Db.Register(driver, "duckdb")
END DbDuckdb.
