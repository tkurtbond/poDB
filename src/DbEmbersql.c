/* DbEmbersql's part in C: converting numbers to and from text, which needs
   the variadic snprintf and errno, and reading a time stamp with a time
   zone, which needs the layout of a C record. */

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <embersql.h>

/* Write v in decimal to out, which holds size bytes. */
void podb_ember_format_int(int64_t v, char *out, size_t size)
{
  snprintf(out, size, "%lld", (long long) v);
}

/* Write v to out, which holds size bytes, with as few digits as it takes to
   read back exactly v: 12.1, not 12.0999999999999996. */
void podb_ember_format_real(double v, char *out, size_t size)
{
  int digits;

  for (digits = 15; digits <= 17; digits++) {
    snprintf(out, size, "%.*g", digits, v);
    if (strtod(out, NULL) == v) break;
  }
}

/* Set *r to v and return 1 if a double can hold v exactly, else return 0. */
int podb_ember_exact_real(int64_t v, double *r)
{
  *r = (double) v;
  return *r < 9223372036854775808.0 && (int64_t) *r == v;
}

/* Parse all of s as an integer into *v and return 1.  Decimal places are
   dropped, without going through a double, so that every digit before them
   counts.  Anything else, or a number out of range, sets *v to 0 and
   returns 0. */
int podb_ember_parse_int(const char *s, int64_t *v)
{
  char *end;
  long long n;
  double d;

  errno = 0;
  n = strtoll(s, &end, 10);
  if (end != s) {
    if (*end == '.')
      do end++; while (*end >= '0' && *end <= '9');
    if (*end == '\0') {
      *v = errno == 0 ? n : 0;
      return errno == 0;
    }
  }
  d = strtod(s, &end);   /* such as 1.5e3 */
  if (end != s && *end == '\0'
      && d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
    *v = (int64_t) d;
    return 1;
  }
  *v = 0;
  return 0;
}

/* Parse all of s as a real number into *v and return 1, or set *v to 0 and
   return 0. */
int podb_ember_parse_real(const char *s, double *v)
{
  char *end;
  double d = strtod(s, &end);

  if (end != s && *end == '\0') {
    *v = d;
    return 1;
  }
  *v = 0;
  return 0;
}

static int days_in(int year, int month)
{
  static const int days[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
  int leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

  return month == 2 && leap ? 29 : days[month - 1];
}

/* Read column i, a TIMESTAMP WITH TIME ZONE that is not NULL, in UTC: part[]
   gets the year, month, day, hour, minute, second and microsecond.  Returns
   0 if it cannot be read or if UTC takes it out of the years 1 to 9999. */
int podb_ember_column_utc(ember_stmt *st, int i, int32_t part[7])
{
  ember_datetime t;
  int minutes;

  if (ember_column_datetime(st, i, &t) != EMBER_OK) return 0;
  minutes = t.hour * 60 + t.minute - t.offset_minutes;
  if (minutes < 0) {
    minutes += 24 * 60;
    if (--t.day < 1) {
      if (--t.month < 1) { t.month = 12; t.year--; }
      t.day = days_in(t.year, t.month);
    }
  } else if (minutes >= 24 * 60) {
    minutes -= 24 * 60;
    if (++t.day > days_in(t.year, t.month)) {
      t.day = 1;
      if (++t.month > 12) { t.month = 1; t.year++; }
    }
  }
  if (t.year < 1 || t.year > 9999) return 0;
  part[0] = t.year; part[1] = t.month; part[2] = t.day;
  part[3] = minutes / 60; part[4] = minutes % 60; part[5] = t.second;
  part[6] = t.microsecond;
  return 1;
}
