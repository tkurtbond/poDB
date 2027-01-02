MODULE DbTenonsql;
(* The TenonSQL driver for Db.  TenonSQL is a library that keeps a database
   in a file, as SQLite does, but with strict types and standard SQL.
   Importing this module registers it under the scheme "tenonsql", so Db.Open
   accepts URLs of these forms:

     tenonsql:demo.db          the file demo.db, relative to the current directory
     tenonsql:///abs/file.db   the file /abs/file.db
     tenonsql::memory:         a new in-memory database
     tenonsql:///:memory:      the same

   The database file is created if it does not exist.  It is not one that
   DbSqlite can share.

   Types are strict, and nothing is rounded or cut short without an error.
   Every parameter has a type, which TenonSQL works out from the SQL, and
   the binders convert to it what they can convert exactly: an integer to a
   DOUBLE PRECISION, 1 and 0 to a BOOLEAN, the text "2026-10-28" to a DATE.
   Any other value fails when it is bound: with errRange if the type is
   right but cannot hold the value, with errSql if the type is wrong.

   Prepare gives TenonSQL the SQL as it is, since it knows ? and :name
   itself, and fills s.params from what TenonSQL found.  A parameter that is
   never bound is NULL.

   ColumnType gives typeInt for the integer types and BOOLEAN (which reads
   as 1 or 0), typeReal for DOUBLE PRECISION, REAL, FLOAT, NUMERIC and
   DECIMAL, typeBlob for BLOB and VARBINARY, and typeText for every other.

   The session's time zone is UTC. *)

IMPORT SYSTEM, Db, DbCStrings;

CONST
  (* tenonsql.h: result codes *)
  tenonOk = 0;
  tenonRange = 12;
  tenonNull = 13;
  tenonRow = 100;
  tenonDone = 101;
  (* tenonsql.h: types *)
  noType = 0;
  booleanType = 1;
  integerType = 2;
  numericType = 3;
  doubleType = 4;
  textType = 5;
  blobType = 6;
  dateType = 7;
  timestampType = 9;
  timestampTzType = 12;
  (* tenonsql.h: flags for tenon_open *)
  openMemory = 4;
  (* SQLSTATEs *)
  lostTransaction = "25P02";   (* an error undid the whole transaction *)

  numberLength = 32;   (* room for any number that C formats *)

TYPE
  Statement = POINTER TO StatementDesc;

  Connection = POINTER TO ConnectionDesc;
  ConnectionDesc = RECORD (Db.ConnectionDesc)
    db: SYSTEM.ADDRESS;     (* tenon_db *, or 0 once closed *)
    statements: Statement;  (* those not finalized, which Close must finalize *)
    changes: HUGEINT        (* the Changes of the last statement to finish *)
  END;

  StatementDesc = RECORD (Db.StatementDesc)
    db: SYSTEM.ADDRESS;       (* the connection's handle, for tenon_errmsg *)
    stmt: SYSTEM.ADDRESS;     (* tenon_stmt *, or 0 once finalized *)
    previous, next: Statement;  (* in the connection's list *)
    onRow: BOOLEAN;           (* the last Step returned a row *)
    ended: BOOLEAN;           (* the run is over, and tenon_reset must come next *)
    changes: HUGEINT          (* the rows this run changed, once it is done *)
  END;

  Driver = POINTER TO DriverDesc;
  DriverDesc = RECORD (Db.DriverDesc) END;

  Text = POINTER TO ARRAY OF CHAR;
  Number = ARRAY numberLength OF CHAR;

VAR
  driver: Driver;
  true, false: ARRAY 2 OF CHAR;   (* what a BOOLEAN reads as: "1" and "0" *)


(* ---- libtenonsql ---- *)

PROCEDURE ["C", "tenon_open"] OpenDatabase (path: SYSTEM.ADDRESS; flags: SYSTEM.CARD32;
    db: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_close"] CloseDatabase (db: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_errmsg"] ErrorMessage (db: SYSTEM.ADDRESS): SYSTEM.ADDRESS;
PROCEDURE ["C", "tenon_sqlstate"] SqlState (db: SYSTEM.ADDRESS): SYSTEM.ADDRESS;
PROCEDURE ["C", "tenon_in_transaction"] InTransaction (db: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_data_version"] DataVersionOf (db, version: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_exec"] ExecuteScript (db, sql: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_prepare"] PrepareStatement (db, sql, stmt, tail: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_parameter_count"] ParameterCount (stmt: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_parameter_type"] ParameterType (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32): SYSTEM.INT32;
PROCEDURE ["C", "tenon_parameter_name"] ParameterName (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32): SYSTEM.ADDRESS;
PROCEDURE ["C", "tenon_bind_null"] BindNullValue (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32): SYSTEM.INT32;
PROCEDURE ["C", "tenon_bind_bool"] BindBoolean (stmt: SYSTEM.ADDRESS;
    i, v: SYSTEM.INT32): SYSTEM.INT32;
PROCEDURE ["C", "tenon_bind_int64"] BindInt64 (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; v: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "tenon_bind_double"] BindDouble (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; v: LONGREAL): SYSTEM.INT32;
PROCEDURE ["C", "tenon_bind_text"] BindTextValue (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; text: SYSTEM.ADDRESS; bytes: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "tenon_bind_from_text"] BindFromText (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; text: SYSTEM.ADDRESS; bytes: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "tenon_bind_blob"] BindBlobValue (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; blob: SYSTEM.ADDRESS; bytes: SYSTEM.INT64): SYSTEM.INT32;
PROCEDURE ["C", "tenon_step"] StepStatement (stmt: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_changes"] ChangesOf (stmt: SYSTEM.ADDRESS): SYSTEM.INT64;
PROCEDURE ["C", "tenon_reset"] ResetStatement (stmt: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_finalize"] FinalizeStatement (stmt: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_count"] ColumnCountOf (stmt: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_name"] ColumnNameOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32): SYSTEM.ADDRESS;
PROCEDURE ["C", "tenon_column_type"] ColumnTypeOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_null"] ColumnNullOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_int64"] ColumnInt64 (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; v: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_double"] ColumnDouble (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; v: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_datetime"] ColumnDateTimeOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; parts: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_blob"] ColumnBlobOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; v, n: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "tenon_column_text"] ColumnTextOf (stmt: SYSTEM.ADDRESS;
    i: SYSTEM.INT32; v, n: SYSTEM.ADDRESS): SYSTEM.INT32;

(* DbTenonsql.c *)
PROCEDURE ["C", "podb_tenon_format_int"] FormatInt (v: SYSTEM.INT64; out, size: SYSTEM.ADDRESS);
PROCEDURE ["C", "podb_tenon_format_real"] FormatReal (v: LONGREAL; out, size: SYSTEM.ADDRESS);
PROCEDURE ["C", "podb_tenon_exact_real"] ExactReal (v: SYSTEM.INT64; r: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_tenon_parse_int"] ParseInt (s, v: SYSTEM.ADDRESS): SYSTEM.INT32;
PROCEDURE ["C", "podb_tenon_parse_real"] ParseReal (s, v: SYSTEM.ADDRESS): SYSTEM.INT32;


(* ---- Helpers ---- *)

PROCEDURE SetTenonError (c: Db.Connection; code: INTEGER; db: SYSTEM.ADDRESS);
(* Set c's error to code, with TenonSQL's message for db. *)
  VAR msg: Db.Message;
BEGIN
  DbCStrings.Copy(ErrorMessage(db), msg);
  Db.SetError(c, code, msg)
END SetTenonError;

PROCEDURE StateIs (db: SYSTEM.ADDRESS; state: ARRAY OF CHAR): BOOLEAN;
(* TRUE if the SQLSTATE of the last error on db is state. *)
  VAR last: ARRAY 6 OF CHAR;
BEGIN
  DbCStrings.Copy(SqlState(db), last);
  RETURN last = state
END StateIs;

PROCEDURE ToInteger (n: SYSTEM.INT32): INTEGER;
(* n as an INTEGER.  INT32 is narrower than LONGINT under -O2 and as wide
   under -OC, and SHORT(LONGINT) is INTEGER under both. *)
  VAR wide: LONGINT;
BEGIN
  wide := n;
  RETURN SHORT(wide)
END ToInteger;

PROCEDURE NewText (VAR s: ARRAY OF CHAR; VAR length: LONGINT): Text;
(* A copy of s up to its 0X, or all of it, with a 0X and room for 16 more
   characters after it; length is the number of characters copied. *)
  VAR t: Text;
BEGIN
  length := 0;
  WHILE (length < LEN(s)) & (s[length] # 0X) DO INC(length) END;
  NEW(t, length + 17);
  IF length > 0 THEN SYSTEM.MOVE(SYSTEM.ADR(s[0]), SYSTEM.ADR(t[0]), length) END;
  t[length] := 0X;
  RETURN t
END NewText;


(* ---- Driver ---- *)

PROCEDURE (d: Driver) Open* (url: ARRAY OF CHAR): Db.Connection;
(* Open or create the database that url names; see the module's comment. *)
  VAR c: Connection; path: Text; i, k: LONGINT; result: SYSTEM.INT32; sql: ARRAY 64 OF CHAR;
BEGIN
  i := 0;
  WHILE url[i] # ":" DO INC(i) END;   (* Db.Open found the colon *)
  INC(i);
  IF (i + 1 < LEN(url)) & (url[i] = "/") & (url[i + 1] = "/") THEN
    INC(i, 2);
    IF (i >= LEN(url)) OR (url[i] # "/") THEN
      Db.lastError := "DbTenonsql: a tenonsql: URL takes no host; use tenonsql:///path for an absolute path";
      RETURN NIL
    END
  END;
  IF (i >= LEN(url)) OR (url[i] = 0X) THEN
    Db.lastError := "DbTenonsql: the URL names no database file";
    RETURN NIL
  END;
  NEW(path, LEN(url) + 1);
  k := 0;
  WHILE (i < LEN(url)) & (url[i] # 0X) DO path[k] := url[i]; INC(k); INC(i) END;
  path[k] := 0X;

  NEW(c); c.err := Db.noError; c.msg[0] := 0X; c.db := 0; c.changes := 0; c.statements := NIL;
  IF (path^ = ":memory:") OR (path^ = "/:memory:") THEN result := OpenDatabase(0, openMemory, SYSTEM.ADR(c.db))
  ELSE result := OpenDatabase(SYSTEM.ADR(path[0]), 0, SYSTEM.ADR(c.db))
  END;
  IF result = tenonOk THEN
    sql := "SET TIME ZONE INTERVAL '0:00' HOUR TO MINUTE";
    result := ExecuteScript(c.db, SYSTEM.ADR(sql))
  END;
  IF result # tenonOk THEN
    IF c.db = 0 THEN Db.lastError := "DbTenonsql: out of memory"
    ELSE DbCStrings.Copy(ErrorMessage(c.db), Db.lastError); result := CloseDatabase(c.db)
    END;
    RETURN NIL
  END;
  RETURN c
END Open;


(* ---- Connection ---- *)

PROCEDURE (c: Connection) Close* ;
(* Close the connection, after finalizing its statements, since TenonSQL
   does not close one that has any.  A transaction still open is rolled
   back.  It leaves c.err as it is. *)
  VAR s: Statement; result: SYSTEM.INT32;
BEGIN
  IF c.db # 0 THEN
    s := c.statements;
    WHILE s # NIL DO
      result := FinalizeStatement(s.stmt); s.stmt := 0; s.onRow := FALSE; s := s.next
    END;
    c.statements := NIL;
    result := CloseDatabase(c.db); c.db := 0
  END
END Close;

PROCEDURE ReadParams (c: Connection; stmt: SYSTEM.ADDRESS; VAR p: Db.Params): BOOLEAN;
(* Fill p with stmt's parameters.  FALSE, with an error, if they break the
   rules that Db.Translate keeps for the other drivers. *)
  VAR i, n: SYSTEM.INT32; name: SYSTEM.ADDRESS;
BEGIN
  p.n := 0; p.named := FALSE;
  n := ParameterCount(stmt);
  IF n > LEN(p.name) THEN Db.SetError(c, Db.errSql, "DbTenonsql: more than 64 parameters"); RETURN FALSE END;
  FOR i := 1 TO n DO
    name := ParameterName(stmt, i);
    IF i = 1 THEN p.named := name # 0
    ELSIF p.named # (name # 0) THEN
      Db.SetError(c, Db.errSql, "DbTenonsql: placeholders mix ? and :name"); RETURN FALSE
    END;
    IF ~DbCStrings.Fits(name, p.name[p.n]) THEN
      Db.SetError(c, Db.errSql, "DbTenonsql: a parameter name is over 31 characters"); RETURN FALSE
    END;
    DbCStrings.Copy(name, p.name[p.n]);
    INC(p.n)
  END;
  RETURN TRUE
END ReadParams;

PROCEDURE NothingIn (c: Connection; sql: SYSTEM.ADDRESS): BOOLEAN;
(* TRUE if the SQL at address sql holds nothing but blanks, semicolons and
   comments: TenonSQL then prepares no statement. *)
  VAR stmt: SYSTEM.ADDRESS; first: CHAR; result: SYSTEM.INT32;
BEGIN
  LOOP
    SYSTEM.GET(sql, first);
    IF first = 0X THEN RETURN TRUE END;
    result := PrepareStatement(c.db, sql, SYSTEM.ADR(stmt), SYSTEM.ADR(sql));
    IF (result # tenonOk) OR (stmt # 0) THEN
      result := FinalizeStatement(stmt);
      RETURN FALSE
    END
  END
END NothingIn;

PROCEDURE (c: Connection) Prepare* (sql: ARRAY OF CHAR; VAR s: Db.Statement): BOOLEAN;
(* Prepare sql as it is, and give each of its parameters the value NULL. *)
  VAR st: Statement; text: Text; length: LONGINT; tail: SYSTEM.ADDRESS; result, i: SYSTEM.INT32;
BEGIN
  c.err := Db.noError;
  s := NIL;
  IF c.db = 0 THEN Db.SetError(c, Db.errSql, "DbTenonsql: the connection is closed"); RETURN FALSE END;
  NEW(st);
  text := NewText(sql, length);
  result := PrepareStatement(c.db, SYSTEM.ADR(text[0]), SYSTEM.ADR(st.stmt), SYSTEM.ADR(tail));
  IF result # tenonOk THEN SetTenonError(c, Db.errSql, c.db); RETURN FALSE END;
  IF st.stmt = 0 THEN Db.SetError(c, Db.errSql, "DbTenonsql: no SQL statement"); RETURN FALSE END;
  IF ~NothingIn(c, tail) THEN Db.SetError(c, Db.errSql, "DbTenonsql: more than one SQL statement")
  ELSIF ReadParams(c, st.stmt, st.params) THEN
    FOR i := 1 TO st.params.n DO result := BindNullValue(st.stmt, i) END
  END;
  IF c.err # Db.noError THEN result := FinalizeStatement(st.stmt); RETURN FALSE END;
  st.conn := c; st.db := c.db; st.onRow := FALSE; st.ended := FALSE; st.changes := 0;
  st.previous := NIL; st.next := c.statements;
  IF st.next # NIL THEN st.next.previous := st END;
  c.statements := st;
  s := st;
  RETURN TRUE
END Prepare;

PROCEDURE (c: Connection) Commit* (): BOOLEAN;
(* Commit the transaction, or roll it back if that fails, so that it has
   ended either way.  A statement that fails undoes only itself, but a full
   disk can undo the whole transaction, and TenonSQL then refuses COMMIT. *)
  VAR code: INTEGER; msg: Db.Message;
BEGIN
  IF c.Exec("COMMIT") THEN RETURN TRUE END;
  IF (c.db # 0) & (InTransaction(c.db) # 0) THEN
    code := c.err; msg := c.msg;
    IF StateIs(c.db, lostTransaction) THEN
      msg := "DbTenonsql: rolled back, not committed, because an error has undone the transaction"
    END;
    IF c.Exec("ROLLBACK") THEN END;
    Db.SetError(c, code, msg)
  END;
  RETURN FALSE
END Commit;

PROCEDURE (c: Connection) Changes* (): HUGEINT;
(* The rows changed by the last statement whose Step returned FALSE at the
   end of its run; 0 if that run failed. *)
BEGIN
  c.err := Db.noError;
  RETURN c.changes
END Changes;

PROCEDURE (c: Connection) DataVersion* (VAR v: HUGEINT): BOOLEAN;
(* Set v to a number that changes when another connection has committed a
   change; see Db. *)
BEGIN
  c.err := Db.noError; v := 0;
  IF c.db = 0 THEN Db.SetError(c, Db.errSql, "DbTenonsql: the connection is closed")
  ELSIF DataVersionOf(c.db, SYSTEM.ADR(v)) # tenonOk THEN SetTenonError(c, Db.errSql, c.db); v := 0
  END;
  RETURN c.err = Db.noError
END DataVersion;


(* ---- Statement: binding ---- *)

PROCEDURE Live (s: Statement): BOOLEAN;
(* Clear s.conn's error; FALSE, with an error, if s is finalized. *)
BEGIN
  s.conn.err := Db.noError;
  IF s.stmt = 0 THEN Db.SetError(s.conn, Db.errSql, "DbTenonsql: the statement is finalized") END;
  RETURN s.stmt # 0
END Live;

PROCEDURE Rewind (s: Statement);
(* Make s ready to be bound or run again if its last run is over, which
   TenonSQL asks for. *)
  VAR result: SYSTEM.INT32;
BEGIN
  IF s.ended THEN result := ResetStatement(s.stmt); s.ended := FALSE END
END Rewind;

PROCEDURE Bindable (s: Statement; i: INTEGER): BOOLEAN;
(* Clear s.conn's error; FALSE, with an error, unless s has a parameter i
   that can be bound now. *)
BEGIN
  IF ~Live(s) THEN RETURN FALSE
  ELSIF (i < 1) OR (i > s.params.n) THEN
    Db.SetBindError(s, Db.errRange, "DbTenonsql: no such parameter"); RETURN FALSE
  END;
  Rewind(s);
  RETURN TRUE
END Bindable;

PROCEDURE CheckBind (s: Statement; result: SYSTEM.INT32);
(* Report a bind that TenonSQL refused.  Text that is not written as its type
   is has a result code of its own, TENON_FORMAT, and so gives errSql. *)
  VAR msg: Db.Message;
BEGIN
  IF result # tenonOk THEN
    DbCStrings.Copy(ErrorMessage(s.db), msg);
    IF result = tenonRange THEN Db.SetBindError(s, Db.errRange, msg)
    ELSE Db.SetBindError(s, Db.errSql, msg)
    END
  END
END CheckBind;

PROCEDURE (s: Statement) BindNull* (i: INTEGER);
(* Bind NULL to parameter i (1-based). *)
BEGIN
  IF Bindable(s, i) THEN CheckBind(s, BindNullValue(s.stmt, i)) END
END BindNull;

PROCEDURE (s: Statement) BindInt* (i: INTEGER; v: HUGEINT);
(* Bind the integer v to parameter i (1-based), as a number, a BOOLEAN (1 or
   0) or text, whichever the parameter is. *)
  VAR type: SYSTEM.INT32; r: LONGREAL; digits: Number;
BEGIN
  IF Bindable(s, i) THEN
    type := ParameterType(s.stmt, i);
    IF type = booleanType THEN
      IF v = 0 THEN CheckBind(s, BindBoolean(s.stmt, i, 0))
      ELSIF v = 1 THEN CheckBind(s, BindBoolean(s.stmt, i, 1))
      ELSE Db.SetBindError(s, Db.errRange, "DbTenonsql: a BOOLEAN takes only the integers 1 and 0")
      END
    ELSIF type = doubleType THEN
      IF ExactReal(v, SYSTEM.ADR(r)) # 0 THEN CheckBind(s, BindDouble(s.stmt, i, r))
      ELSE Db.SetBindError(s, Db.errRange, "DbTenonsql: a DOUBLE PRECISION cannot hold the integer exactly")
      END
    ELSIF type = textType THEN
      FormatInt(v, SYSTEM.ADR(digits), LEN(digits));
      CheckBind(s, BindTextValue(s.stmt, i, SYSTEM.ADR(digits), -1))
    ELSE CheckBind(s, BindInt64(s.stmt, i, v))
    END
  END
END BindInt;

PROCEDURE (s: Statement) BindReal* (i: INTEGER; v: LONGREAL);
(* Bind the real number v to parameter i (1-based).  For a parameter of an
   exact type it is the shortest decimal number that reads as v, so 12.1 is
   12.1 in a NUMERIC; one with too many decimal places is refused.  So is,
   for a REAL, a number that only a DOUBLE PRECISION can hold. *)
  VAR type: SYSTEM.INT32; digits: Number;
BEGIN
  IF Bindable(s, i) THEN
    type := ParameterType(s.stmt, i);
    IF (type = integerType) OR (type = numericType) THEN
      IF ABS(v) <= MAX(LONGREAL) THEN   (* FALSE for a NaN too *)
        FormatReal(v, SYSTEM.ADR(digits), LEN(digits));
        CheckBind(s, BindFromText(s.stmt, i, SYSTEM.ADR(digits), -1))
      ELSE Db.SetBindError(s, Db.errRange, "DbTenonsql: an infinity or NaN is not an exact number")
      END
    ELSIF type = textType THEN
      FormatReal(v, SYSTEM.ADR(digits), LEN(digits));
      CheckBind(s, BindTextValue(s.stmt, i, SYSTEM.ADR(digits), -1))
    ELSE CheckBind(s, BindDouble(s.stmt, i, v))
    END
  END
END BindReal;

PROCEDURE Matches (VAR t: ARRAY OF CHAR; from: LONGINT; pattern: ARRAY OF CHAR): BOOLEAN;
(* TRUE if t from from on starts with pattern, in which 9 is any digit. *)
  VAR k: LONGINT;
BEGIN
  k := 0;
  WHILE (k < LEN(pattern)) & (pattern[k] # 0X) DO
    IF from + k >= LEN(t) THEN RETURN FALSE
    ELSIF pattern[k] = "9" THEN
      IF (t[from + k] < "0") OR (t[from + k] > "9") THEN RETURN FALSE END
    ELSIF t[from + k] # pattern[k] THEN RETURN FALSE
    END;
    INC(k)
  END;
  RETURN TRUE
END Matches;

PROCEDURE Append (VAR t: ARRAY OF CHAR; VAR length: LONGINT; s: ARRAY OF CHAR);
(* Append s, for which t has room. *)
  VAR k: LONGINT;
BEGIN
  k := 0;
  WHILE (k < LEN(s)) & (s[k] # 0X) DO t[length] := s[k]; INC(length); INC(k) END;
  t[length] := 0X
END Append;

PROCEDURE FitDateTime (VAR t: ARRAY OF CHAR; VAR length: LONGINT; type: SYSTEM.INT32);
(* Make the date or time stamp t, as BindDate and BindDateTime write it, fit
   a parameter of type: a time stamp gets the time 00:00:00 if it has none,
   and the offset of UTC if it needs one and has none; a date loses a time of
   00:00:00.  Other text stays as it is, for TenonSQL to judge. *)
  VAR i: LONGINT;
BEGIN
  IF ~Matches(t, 0, "9999-99-99") THEN RETURN END;
  IF type = dateType THEN
    IF (length = 19) & Matches(t, 10, " 00:00:00") THEN length := 10; t[10] := 0X END
  ELSE
    IF length = 10 THEN Append(t, length, " 00:00:00") END;
    IF (type = timestampTzType) & Matches(t, 10, " 99:99:99") THEN
      i := 19;
      IF t[i] = "." THEN REPEAT INC(i) UNTIL (t[i] < "0") OR (t[i] > "9") END;
      IF i = length THEN Append(t, length, "+00:00") END
    END
  END
END FitDateTime;

PROCEDURE (s: Statement) BindText* (i: INTEGER; v: ARRAY OF CHAR);
(* Bind the text v, up to its 0X, to parameter i (1-based).  For a parameter
   that is not text, v is a value of its type as ColumnText gives it.  A BLOB
   gets v's characters as its bytes. *)
  VAR type: SYSTEM.INT32; text: Text; length: LONGINT;
BEGIN
  IF Bindable(s, i) THEN
    type := ParameterType(s.stmt, i);
    text := NewText(v, length);
    IF (type = textType) OR (type = noType) THEN
      CheckBind(s, BindTextValue(s.stmt, i, SYSTEM.ADR(text[0]), length))
    ELSIF type = blobType THEN   (* BindFromText would take v for hexadecimal *)
      CheckBind(s, BindBlobValue(s.stmt, i, SYSTEM.ADR(text[0]), length))
    ELSIF (type = booleanType) & (length = 1) & ((text[0] = "1") OR (text[0] = "0")) THEN
      CheckBind(s, BindBoolean(s.stmt, i, ORD(text[0]) - ORD("0")))
    ELSE
      IF (type = dateType) OR (type = timestampType) OR (type = timestampTzType) THEN
        FitDateTime(text^, length, type)
      END;
      CheckBind(s, BindFromText(s.stmt, i, SYSTEM.ADR(text[0]), length))
    END
  END
END BindText;

PROCEDURE (s: Statement) BindBlob* (i: INTEGER; VAR v: ARRAY OF CHAR; n: LONGINT);
(* Bind v[0] .. v[n-1] as a BLOB to parameter i (1-based). *)
BEGIN
  IF Bindable(s, i) THEN
    IF (n < 0) OR (n > LEN(v)) THEN
      Db.SetBindError(s, Db.errRange, "DbTenonsql: BindBlob's length is outside the array")
    ELSE CheckBind(s, BindBlobValue(s.stmt, i, SYSTEM.ADR(v), n))
    END
  END
END BindBlob;


(* ---- Statement: stepping ---- *)

PROCEDURE (s: Statement) Step* (): BOOLEAN;
(* Advance to the next row: TRUE if there is one, FALSE when the statement
   is done or has failed (then s.conn.err says which).  After that, it runs
   the statement again.  If a bind failed, it runs nothing and reports
   that. *)
  VAR result: SYSTEM.INT32;
BEGIN
  s.onRow := FALSE;
  IF ~Live(s) THEN RETURN FALSE
  ELSIF Db.BindFailed(s) THEN s.changes := 0; s.conn(Connection).changes := 0
  ELSE
    Rewind(s);
    s.changes := 0;
    result := StepStatement(s.stmt);
    IF result = tenonRow THEN s.onRow := TRUE
    ELSE
      s.ended := TRUE;
      IF result = tenonDone THEN s.changes := ChangesOf(s.stmt)
      ELSE SetTenonError(s.conn, Db.errSql, s.db)
      END;
      s.conn(Connection).changes := s.changes
    END
  END;
  RETURN s.onRow
END Step;

PROCEDURE (s: Statement) Reset* ;
(* Rewind the statement so it can be stepped again.  Its parameters keep
   their values until they are bound again. *)
  VAR result: SYSTEM.INT32;
BEGIN
  s.changes := 0; s.onRow := FALSE;
  IF Live(s) THEN
    Db.ResetBindError(s);
    result := ResetStatement(s.stmt); s.ended := FALSE
  END
END Reset;

PROCEDURE (s: Statement) Finalize* ;
(* Free the statement.  Finalizing it again does nothing.  It leaves
   s.conn.err as it is, so a failed Step is still reported after it. *)
  VAR c: Connection; result: SYSTEM.INT32;
BEGIN
  s.onRow := FALSE;
  IF s.stmt # 0 THEN
    c := s.conn(Connection);
    result := FinalizeStatement(s.stmt); s.stmt := 0;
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

PROCEDURE OnColumn (s: Statement; i: INTEGER): BOOLEAN;
(* Clear s.conn's error; FALSE, with errRange, unless s is on a row that has
   a column i. *)
BEGIN
  IF ~Live(s) THEN RETURN FALSE
  ELSIF ~s.onRow THEN Db.SetError(s.conn, Db.errRange, "DbTenonsql: no current row"); RETURN FALSE
  ELSIF (i < 0) OR (i >= ColumnCountOf(s.stmt)) THEN
    Db.SetError(s.conn, Db.errRange, "DbTenonsql: no such column"); RETURN FALSE
  END;
  RETURN TRUE
END OnColumn;

PROCEDURE ValueOf (s: Statement; i: INTEGER; bytes: BOOLEAN; VAR p, n: SYSTEM.ADDRESS): BOOLEAN;
(* Set p and n to the address and length of column i's value: a BLOB's bytes
   if bytes is TRUE, otherwise its text, with a BOOLEAN as 1 or 0.  FALSE,
   with p and n 0, if it is NULL or cannot be read, which sets an error. *)
  VAR type, result: SYSTEM.INT32; first: CHAR;
BEGIN
  p := 0; n := 0;
  IF ~OnColumn(s, i) THEN RETURN FALSE END;
  type := ColumnTypeOf(s.stmt, i);
  IF bytes & (type = blobType) THEN result := ColumnBlobOf(s.stmt, i, SYSTEM.ADR(p), SYSTEM.ADR(n))
  ELSE result := ColumnTextOf(s.stmt, i, SYSTEM.ADR(p), SYSTEM.ADR(n))
  END;
  IF result # tenonOk THEN
    IF result # tenonNull THEN SetTenonError(s.conn, Db.errSql, s.db) END;
    p := 0; n := 0;
    RETURN FALSE
  END;
  IF type = booleanType THEN
    SYSTEM.GET(p, first);
    IF first = "T" THEN p := SYSTEM.ADR(true) ELSE p := SYSTEM.ADR(false) END;
    n := 1
  END;
  RETURN TRUE
END ValueOf;

PROCEDURE IsBlob (s: Statement; i: INTEGER): BOOLEAN;
(* TRUE, with errRange, if column i is a BLOB, whose text is hexadecimal and
   must not be taken for a number. *)
BEGIN
  IF ColumnTypeOf(s.stmt, i) # blobType THEN RETURN FALSE END;
  Db.SetError(s.conn, Db.errRange, "DbTenonsql: a BLOB is not a number");
  RETURN TRUE
END IsBlob;

PROCEDURE (s: Statement) ColumnCount* (): INTEGER;
(* Number of columns in the statement's result. *)
BEGIN
  IF ~Live(s) THEN RETURN 0 END;
  RETURN ToInteger(ColumnCountOf(s.stmt))
END ColumnCount;

PROCEDURE (s: Statement) ColumnName* (i: INTEGER; VAR out: ARRAY OF CHAR);
(* Name of result column i (0-based), truncated to fit out.  It is ""
   for an expression that the SQL gives no name. *)
BEGIN
  out[0] := 0X;
  IF Live(s) THEN
    IF (i >= 0) & (i < ColumnCountOf(s.stmt)) THEN DbCStrings.Copy(ColumnNameOf(s.stmt, i), out)
    ELSE Db.SetError(s.conn, Db.errRange, "DbTenonsql: no such column")
    END
  END
END ColumnName;

PROCEDURE (s: Statement) ColumnType* (i: INTEGER): INTEGER;
(* The type of column i, or Db.typeNull if its value in the current row is
   NULL.  It does not read the value, which may be a large BLOB. *)
  VAR type: SYSTEM.INT32;
BEGIN
  IF ~OnColumn(s, i) OR (ColumnNullOf(s.stmt, i) = tenonNull) THEN RETURN Db.typeNull END;
  type := ColumnTypeOf(s.stmt, i);
  IF (type = integerType) OR (type = booleanType) THEN RETURN Db.typeInt
  ELSIF (type = doubleType) OR (type = numericType) THEN RETURN Db.typeReal
  ELSIF type = blobType THEN RETURN Db.typeBlob
  ELSE RETURN Db.typeText
  END
END ColumnType;

PROCEDURE (s: Statement) ColumnInt* (i: INTEGER): HUGEINT;
(* Column i's value as an integer; 0 for NULL.  A real number is truncated
   toward zero.  A value that is not a number, or is outside HUGEINT's
   range, gives 0 and errRange. *)
  VAR p, n: SYSTEM.ADDRESS; v: HUGEINT;
BEGIN
  v := 0;
  IF ~OnColumn(s, i) THEN RETURN 0 END;
  IF ColumnTypeOf(s.stmt, i) = integerType THEN   (* which fits, or is NULL and gives 0 *)
    IF ColumnInt64(s.stmt, i, SYSTEM.ADR(v)) = tenonOk THEN END
  ELSIF ValueOf(s, i, TRUE, p, n) & ~IsBlob(s, i) THEN
    IF ParseInt(p, SYSTEM.ADR(v)) = 0 THEN
      Db.SetError(s.conn, Db.errRange, "DbTenonsql: the value is not an integer")
    END
  END;
  RETURN v
END ColumnInt;

PROCEDURE (s: Statement) ColumnReal* (i: INTEGER): LONGREAL;
(* Column i's value as a real number; 0 for NULL.  A value that is not a
   number gives 0 and errRange. *)
  VAR p, n: SYSTEM.ADDRESS; v: LONGREAL;
BEGIN
  v := 0;
  IF ~OnColumn(s, i) THEN RETURN 0 END;
  IF ColumnTypeOf(s.stmt, i) = doubleType THEN
    IF ColumnDouble(s.stmt, i, SYSTEM.ADR(v)) = tenonOk THEN END
  ELSIF ValueOf(s, i, TRUE, p, n) & ~IsBlob(s, i) THEN
    IF ParseReal(p, SYSTEM.ADR(v)) = 0 THEN
      Db.SetError(s.conn, Db.errRange, "DbTenonsql: the value is not a number")
    END
  END;
  RETURN v
END ColumnReal;

PROCEDURE (s: Statement) ColumnText* (i: INTEGER; VAR out: ARRAY OF CHAR);
(* Column i's value as text, truncated to fit out; "" for NULL.  A BLOB
   gives its bytes in hexadecimal. *)
  VAR p, n: SYSTEM.ADDRESS;
BEGIN
  out[0] := 0X;
  IF ValueOf(s, i, FALSE, p, n) THEN DbCStrings.Copy(p, out) END
END ColumnText;

PROCEDURE (s: Statement) ColumnBlob* (i: INTEGER; VAR out: ARRAY OF CHAR): LONGINT;
(* Copy as many of column i's bytes as fit into out and return its whole
   length; 0 for NULL.  A value that is not a BLOB gives the bytes of its
   text. *)
  VAR p, bytes: SYSTEM.ADDRESS; wide: HUGEINT; length, n: LONGINT;
BEGIN
  IF ~ValueOf(s, i, TRUE, p, bytes) THEN RETURN 0 END;
  wide := bytes;
  IF wide > MAX(LONGINT) THEN
    Db.SetError(s.conn, Db.errRange, "DbTenonsql: the value is too long"); RETURN 0
  END;
  length := SYSTEM.VAL(LONGINT, bytes);
  n := length;
  IF n > LEN(out) THEN n := LEN(out) END;
  IF n > 0 THEN SYSTEM.MOVE(p, SYSTEM.ADR(out[0]), n) END;
  RETURN length
END ColumnBlob;

PROCEDURE (s: Statement) ColumnDateTime* (i: INTEGER; VAR d: Db.DateTime);
(* Column i's date and time.  A TIMESTAMP WITH TIME ZONE is given in UTC,
   also if the program has set another time zone.  A value of any other type
   is read as Db reads it. *)
  VAR part: ARRAY 7 OF SYSTEM.INT32;   (* a tenon_datetime: seven ints *)
      type, result: SYSTEM.INT32; k: INTEGER;
BEGIN
  type := noType;
  IF s.stmt # 0 THEN type := ColumnTypeOf(s.stmt, i) END;
  IF (type # dateType) & (type # timestampType) & (type # timestampTzType) THEN s.ColumnDateTime^(i, d)
  ELSE
    FOR k := 0 TO 6 DO part[k] := 0 END;
    IF OnColumn(s, i) THEN
      result := ColumnDateTimeOf(s.stmt, i, SYSTEM.ADR(part));   (* all 0 for NULL *)
      IF (result # tenonOk) & (result # tenonNull) THEN SetTenonError(s.conn, Db.errSql, s.db) END
    END;
    d.year := ToInteger(part[0]); d.month := ToInteger(part[1]); d.day := ToInteger(part[2]);
    d.hour := ToInteger(part[3]); d.minute := ToInteger(part[4]); d.second := ToInteger(part[5]);
    d.microsecond := part[6]
  END
END ColumnDateTime;


BEGIN
  true := "1"; false := "0";
  NEW(driver);
  Db.Register(driver, "tenonsql")
END DbTenonsql.
