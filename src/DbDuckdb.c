/* DbDuckdb's part in C.  DuckDB gives a result as chunks of typed column
   vectors, and passes some records by value (duckdb_result to
   duckdb_fetch_chunk, for one), which Oberon cannot do.  So this part runs a
   statement, moves through the rows and reads the values; the Oberon part
   sees a Run only as an address.

   A result is held whole, so that the connection is free for other
   statements while it is read. */

#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <duckdb.h>

typedef struct {
  duckdb_result result;
  duckdb_statement_type kind;
  bool has_rows;            /* it is a query, or has RETURNING */
  duckdb_data_chunk chunk;  /* the current chunk, or NULL */
  idx_t row, rows;          /* the current row in it, and how many it has */
  int64_t seen;             /* the rows stepped through */
  char *text;               /* the last value made into text */
} Run;

static void copy_message(const char *message, char *out, size_t size)
{
  snprintf(out, size, "%s", message != NULL && *message != '\0' ? message : "DbDuckdb: unknown error");
}


/* ---- Connections and statements ---- */

/* Everything this program opens goes through one cache: opened directly, a
   file could be open twice in one program as two databases that overwrite
   each other's changes, since DuckDB's lock on the file only keeps other
   processes out.  The cache lasts while anything is open. */
static duckdb_instance_cache cache;
static int open_count;

/* Close what podb_duck_open opened.  Every Run on conn must have ended: one
   that is left keeps the database half open, and DuckDB then waits for ever
   when the same file is opened again. */
void podb_duck_close(duckdb_database *db, duckdb_connection *conn)
{
  duckdb_disconnect(conn);
  duckdb_close(db);
  open_count--;
  if (open_count == 0) duckdb_destroy_instance_cache(&cache);
}

/* Connect to the database at path, with UTC as the session's time zone.  On
   failure returns 0, and nothing stays open. */
int podb_duck_open(const char *path, duckdb_database *db, duckdb_connection *conn,
                   char *message, size_t size)
{
  char *error = NULL;
  duckdb_result result;
  int ok = 0;

  *db = NULL; *conn = NULL;
  if (open_count == 0) cache = duckdb_create_instance_cache();
  open_count++;
  if (duckdb_get_or_create_from_cache(cache, path, db, NULL, &error) != DuckDBSuccess) {
    copy_message(error, message, size);
    duckdb_free(error);
  } else if (duckdb_connect(*db, conn) != DuckDBSuccess) {
    copy_message("DbDuckdb: cannot connect to the database", message, size);
  } else {
    ok = duckdb_query(*conn, "SET SESSION TimeZone = 'UTC'", &result) == DuckDBSuccess;
    if (!ok) copy_message(duckdb_result_error(&result), message, size);
    duckdb_destroy_result(&result);
  }
  if (!ok) podb_duck_close(db, conn);
  return ok;
}

/* 1 if a statement has failed in the open transaction, after which DuckDB
   refuses every statement but takes a COMMIT for a ROLLBACK. */
int podb_duck_aborted(duckdb_connection conn)
{
  duckdb_result result;
  int failed = duckdb_query(conn, "SELECT 1", &result) != DuckDBSuccess;

  duckdb_destroy_result(&result);
  return failed;
}

/* Prepare sql, which must be one statement.  On failure returns 0. */
int podb_duck_prepare(duckdb_connection conn, const char *sql, duckdb_prepared_statement *stmt,
                      char *message, size_t size)
{
  duckdb_extracted_statements all;
  idx_t n = duckdb_extract_statements(conn, sql, &all);
  int ok = 0;

  *stmt = NULL;
  if (n == 0) {
    const char *error = duckdb_extract_statements_error(all);
    copy_message(error != NULL && *error != '\0' ? error : "DbDuckdb: no SQL statement", message, size);
  } else if (n > 1) {
    copy_message("DbDuckdb: more than one SQL statement", message, size);
  } else if (duckdb_prepare_extracted_statement(conn, all, 0, stmt) != DuckDBSuccess) {
    copy_message(duckdb_prepare_error(*stmt), message, size);
    duckdb_destroy_prepare(stmt);
  } else {
    ok = 1;
  }
  duckdb_destroy_extracted(&all);
  return ok;
}

/* The number of columns in stmt's result.  DuckDB gives a statement that
   returns no rows one column, Count or Success, which is not counted. */
int podb_duck_column_count(duckdb_prepared_statement stmt)
{
  int n = (int) duckdb_prepared_statement_column_count(stmt);

  if (n == 1 && duckdb_prepared_statement_type(stmt) != DUCKDB_STATEMENT_TYPE_SELECT) {
    duckdb_type type = duckdb_prepared_statement_column_type(stmt, 0);
    const char *name = duckdb_prepared_statement_column_name(stmt, 0);
    if (name != NULL && ((type == DUCKDB_TYPE_BIGINT && strcmp(name, "Count") == 0)
                         || (type == DUCKDB_TYPE_BOOLEAN && strcmp(name, "Success") == 0)))
      n = 0;
    duckdb_free((void *) name);
  }
  return n;
}

/* Copy the name of stmt's column i to out, cut to fit its size bytes. */
void podb_duck_column_name(duckdb_prepared_statement stmt, int i, char *out, size_t size)
{
  const char *name = duckdb_prepared_statement_column_name(stmt, i);

  snprintf(out, size, "%s", name != NULL ? name : "");
  duckdb_free((void *) name);
}


/* ---- Running ---- */

void podb_duck_end(Run *run)
{
  if (run->chunk != NULL) duckdb_destroy_data_chunk(&run->chunk);
  duckdb_destroy_result(&run->result);
  duckdb_free(run->text);
  free(run);
}

/* Run stmt to its end, and return its result, before the first row; or
   NULL if it failed. */
Run *podb_duck_run(duckdb_prepared_statement stmt, char *message, size_t size)
{
  Run *run = calloc(1, sizeof *run);

  if (run == NULL) {
    copy_message("DbDuckdb: out of memory", message, size);
    return NULL;
  }
  run->kind = duckdb_prepared_statement_type(stmt);
  if (duckdb_execute_prepared(stmt, &run->result) != DuckDBSuccess) {
    copy_message(duckdb_result_error(&run->result), message, size);
    podb_duck_end(run);
    return NULL;
  }
  run->has_rows = duckdb_result_return_type(run->result) == DUCKDB_RESULT_TYPE_QUERY_RESULT;
  return run;
}

/* Move to the next row: 1 if there is one, 0 at the end, -1 on an error. */
int podb_duck_step(Run *run, char *message, size_t size)
{
  const char *error;

  if (!run->has_rows) return 0;
  run->row++;
  while (run->chunk == NULL || run->row >= run->rows) {
    if (run->chunk != NULL) duckdb_destroy_data_chunk(&run->chunk);
    run->chunk = duckdb_fetch_chunk(run->result);
    if (run->chunk == NULL) {
      error = duckdb_result_error(&run->result);
      if (error == NULL || *error == '\0') return 0;
      copy_message(error, message, size);
      return -1;
    }
    run->row = 0;
    run->rows = duckdb_data_chunk_get_size(run->chunk);
  }
  run->seen++;
  return 1;
}

/* The rows that run, which is at its end, inserted, updated or deleted.
   DuckDB does not count them when there is a RETURNING, but then each gave
   a row. */
int64_t podb_duck_changes(Run *run)
{
  switch (run->kind) {
  case DUCKDB_STATEMENT_TYPE_INSERT:
  case DUCKDB_STATEMENT_TYPE_UPDATE:
  case DUCKDB_STATEMENT_TYPE_DELETE:
  case DUCKDB_STATEMENT_TYPE_MERGE_INTO:
    return run->has_rows ? run->seen : (int64_t) duckdb_rows_changed(&run->result);
  default:
    return 0;
  }
}


/* ---- Reading values ---- */

/* The type of column i, or DUCKDB_TYPE_INVALID (0) if its value in the
   current row is NULL. */
int podb_duck_type(Run *run, int i)
{
  uint64_t *validity = duckdb_vector_get_validity(duckdb_data_chunk_get_vector(run->chunk, i));

  if (validity != NULL && !duckdb_validity_row_is_valid(validity, run->row)) return DUCKDB_TYPE_INVALID;
  return duckdb_column_type(&run->result, i);
}

static duckdb_value decimal_value(Run *run, int i, const void *data)
{
  duckdb_logical_type type = duckdb_column_logical_type(&run->result, i);
  duckdb_decimal d;
  int64_t n = 0;
  bool wide = false;

  d.width = duckdb_decimal_width(type);
  d.scale = duckdb_decimal_scale(type);
  switch (duckdb_decimal_internal_type(type)) {
  case DUCKDB_TYPE_SMALLINT: n = ((const int16_t *) data)[run->row]; break;
  case DUCKDB_TYPE_INTEGER: n = ((const int32_t *) data)[run->row]; break;
  case DUCKDB_TYPE_BIGINT: n = ((const int64_t *) data)[run->row]; break;
  default: wide = true; break;
  }
  if (wide) d.value = ((const duckdb_hugeint *) data)[run->row];
  else { d.value.lower = (uint64_t) n; d.value.upper = n < 0 ? -1 : 0; }
  duckdb_destroy_logical_type(&type);
  return duckdb_create_decimal(d);
}

static char *enum_text(Run *run, int i, const void *data)
{
  duckdb_logical_type type = duckdb_column_logical_type(&run->result, i);
  idx_t n;
  char *text;

  switch (duckdb_enum_internal_type(type)) {
  case DUCKDB_TYPE_UTINYINT: n = ((const uint8_t *) data)[run->row]; break;
  case DUCKDB_TYPE_USMALLINT: n = ((const uint16_t *) data)[run->row]; break;
  default: n = ((const uint32_t *) data)[run->row]; break;
  }
  text = duckdb_enum_dictionary_value(type, n);
  duckdb_destroy_logical_type(&type);
  return text;
}

/* Set *p and *n to the text of column i, which is not NULL, or to a BLOB's
   bytes; they last until the next call or step.  A BOOLEAN is 1 or 0.  The
   text need not end with a 0.  Returns 0 for a type with no text here: the
   nested ones and a few rare ones. */
int podb_duck_text(Run *run, int i, const char **p, size_t *n)
{
  const void *data = duckdb_vector_get_data(duckdb_data_chunk_get_vector(run->chunk, i));
  duckdb_value value = NULL;
  char *text = NULL;

#define VALUE(TYPE, C, CREATE) \
  case TYPE: value = CREATE(((const C *) data)[run->row]); break;

  switch (duckdb_column_type(&run->result, i)) {
  case DUCKDB_TYPE_VARCHAR:
  case DUCKDB_TYPE_BLOB: {
    duckdb_string_t *s = (duckdb_string_t *) data + run->row;
    *p = duckdb_string_t_data(s);
    *n = duckdb_string_t_length(*s);
    return 1;
  }
  case DUCKDB_TYPE_BOOLEAN:
    *p = ((const bool *) data)[run->row] ? "1" : "0";
    *n = 1;
    return 1;
  case DUCKDB_TYPE_DECIMAL: value = decimal_value(run, i, data); break;
  case DUCKDB_TYPE_ENUM: text = enum_text(run, i, data); break;
  case DUCKDB_TYPE_UUID: {   /* stored with its first bit turned over, so that it sorts */
    duckdb_hugeint h = ((const duckdb_hugeint *) data)[run->row];
    duckdb_uhugeint u;
    u.lower = h.lower;
    u.upper = (uint64_t) h.upper ^ ((uint64_t) 1 << 63);
    value = duckdb_create_uuid(u);
    break;
  }
  VALUE(DUCKDB_TYPE_TINYINT, int8_t, duckdb_create_int8)
  VALUE(DUCKDB_TYPE_SMALLINT, int16_t, duckdb_create_int16)
  VALUE(DUCKDB_TYPE_INTEGER, int32_t, duckdb_create_int32)
  VALUE(DUCKDB_TYPE_BIGINT, int64_t, duckdb_create_int64)
  VALUE(DUCKDB_TYPE_UTINYINT, uint8_t, duckdb_create_uint8)
  VALUE(DUCKDB_TYPE_USMALLINT, uint16_t, duckdb_create_uint16)
  VALUE(DUCKDB_TYPE_UINTEGER, uint32_t, duckdb_create_uint32)
  VALUE(DUCKDB_TYPE_UBIGINT, uint64_t, duckdb_create_uint64)
  VALUE(DUCKDB_TYPE_HUGEINT, duckdb_hugeint, duckdb_create_hugeint)
  VALUE(DUCKDB_TYPE_UHUGEINT, duckdb_uhugeint, duckdb_create_uhugeint)
  VALUE(DUCKDB_TYPE_FLOAT, float, duckdb_create_float)
  VALUE(DUCKDB_TYPE_DOUBLE, double, duckdb_create_double)
  VALUE(DUCKDB_TYPE_DATE, duckdb_date, duckdb_create_date)
  VALUE(DUCKDB_TYPE_TIME, duckdb_time, duckdb_create_time)
  VALUE(DUCKDB_TYPE_TIME_NS, duckdb_time_ns, duckdb_create_time_ns)
  VALUE(DUCKDB_TYPE_TIME_TZ, duckdb_time_tz, duckdb_create_time_tz_value)
  VALUE(DUCKDB_TYPE_TIMESTAMP, duckdb_timestamp, duckdb_create_timestamp)
  VALUE(DUCKDB_TYPE_TIMESTAMP_S, duckdb_timestamp_s, duckdb_create_timestamp_s)
  VALUE(DUCKDB_TYPE_TIMESTAMP_MS, duckdb_timestamp_ms, duckdb_create_timestamp_ms)
  VALUE(DUCKDB_TYPE_TIMESTAMP_NS, duckdb_timestamp_ns, duckdb_create_timestamp_ns)
  VALUE(DUCKDB_TYPE_TIMESTAMP_TZ, duckdb_timestamp, duckdb_create_timestamp_tz)
  VALUE(DUCKDB_TYPE_INTERVAL, duckdb_interval, duckdb_create_interval)
  default: return 0;
  }
#undef VALUE
  if (value != NULL) {
    text = duckdb_get_varchar(value);
    duckdb_destroy_value(&value);
  }
  if (text == NULL) return 0;
  duckdb_free(run->text);
  run->text = text;
  *p = text;
  *n = strlen(text);
  return 1;
}

/* Copy column i's text to out, which holds size bytes, for strtoll and
   strtod.  Returns 0 if it has none or is too long to be a number. */
static int number_text(Run *run, int i, char *out, size_t size)
{
  const char *p;
  size_t n;

  if (!podb_duck_text(run, i, &p, &n) || n >= size) return 0;
  memcpy(out, p, n);
  out[n] = '\0';
  return strlen(out) == n;
}

/* Truncate d into *v and return 1, or return 0 if it is out of range. */
static int truncated(double d, int64_t *v)
{
  if (!(d >= -9223372036854775808.0 && d < 9223372036854775808.0)) return 0;
  *v = (int64_t) d;
  return 1;
}

/* Set *v to column i, which is not NULL, as an integer, and return 1.
   Decimal places are dropped.  Returns 0, with *v 0, if it is not a number
   or out of range. */
int podb_duck_int(Run *run, int i, int64_t *v)
{
  const void *data = duckdb_vector_get_data(duckdb_data_chunk_get_vector(run->chunk, i));
  char text[400], *end;
  long long n;

  *v = 0;
  switch (duckdb_column_type(&run->result, i)) {
  case DUCKDB_TYPE_INTEGER: *v = ((const int32_t *) data)[run->row]; return 1;
  case DUCKDB_TYPE_BIGINT: *v = ((const int64_t *) data)[run->row]; return 1;
  case DUCKDB_TYPE_DOUBLE: return truncated(((const double *) data)[run->row], v);
  default: break;
  }
  if (!number_text(run, i, text, sizeof text)) return 0;
  errno = 0;
  n = strtoll(text, &end, 10);
  if (end != text) {
    if (*end == '.')   /* a DECIMAL, all of whose digits count */
      do end++; while (*end >= '0' && *end <= '9');
    if (*end == '\0') {
      if (errno != 0) return 0;
      *v = n;
      return 1;
    }
  }
  {
    double d = strtod(text, &end);   /* such as 1.5e3 */
    return end != text && *end == '\0' && truncated(d, v);
  }
}

/* Set *v to column i, which is not NULL, as a real number, and return 1, or
   return 0, with *v 0, if it is not a number. */
int podb_duck_real(Run *run, int i, double *v)
{
  char text[400], *end;

  *v = 0;
  if (duckdb_column_type(&run->result, i) == DUCKDB_TYPE_DOUBLE) {
    *v = ((const double *) duckdb_vector_get_data(duckdb_data_chunk_get_vector(run->chunk, i)))[run->row];
    return 1;
  }
  if (!number_text(run, i, text, sizeof text)) return 0;
  *v = strtod(text, &end);
  if (end != text && *end == '\0') return 1;
  *v = 0;
  return 0;
}
