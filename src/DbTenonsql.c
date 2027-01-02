/* DbTenonsql's part in C: converting numbers to and from text, which needs
   the variadic snprintf and errno. */

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

/* Write v in decimal to out, which holds size bytes. */
void podb_tenon_format_int(int64_t v, char *out, size_t size)
{
  snprintf(out, size, "%lld", (long long) v);
}

/* Write v to out, which holds size bytes, with as few digits as it takes to
   read back exactly v: 12.1, not 12.0999999999999996. */
void podb_tenon_format_real(double v, char *out, size_t size)
{
  int digits;

  for (digits = 15; digits <= 17; digits++) {
    snprintf(out, size, "%.*g", digits, v);
    if (strtod(out, NULL) == v) break;
  }
}

/* Set *r to v and return 1 if a double can hold v exactly, else return 0. */
int podb_tenon_exact_real(int64_t v, double *r)
{
  *r = (double) v;
  return *r < 9223372036854775808.0 && (int64_t) *r == v;
}

/* Parse all of s as an integer into *v and return 1.  Decimal places are
   dropped, without going through a double, so that every digit before them
   counts.  Anything else, or a number out of range, sets *v to 0 and
   returns 0. */
int podb_tenon_parse_int(const char *s, int64_t *v)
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
int podb_tenon_parse_real(const char *s, double *v)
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
