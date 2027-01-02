/* DbTenonsql's part in C: converting numbers to and from text, which needs
   the variadic snprintf and errno. */

#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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

/* The same without an exponent, which TenonSQL does not take in an exact
   number: 0.00001, not 1e-05.  size must be at least 400.  Returns 0, with
   out empty, if v is an infinity or not a number. */
int podb_tenon_format_exact(double v, char *out, size_t size)
{
  char e[40], digits[20];
  int precision, exponent, count, i;
  size_t o = 0;
  const char *p;

  out[0] = '\0';
  if (!isfinite(v) || size < 400) return 0;
  for (precision = 14; precision <= 16; precision++) {
    snprintf(e, sizeof e, "%.*e", precision, v);
    if (strtod(e, NULL) == v) break;
  }
  count = 0;
  for (p = e; *p != 'e'; p++)
    if (*p >= '0' && *p <= '9') digits[count++] = *p;
  exponent = atoi(p + 1);
  while (count > 1 && digits[count - 1] == '0') count--;

  if (e[0] == '-') out[o++] = '-';
  if (exponent < 0) {
    out[o++] = '0'; out[o++] = '.';
    for (i = -1; i > exponent; i--) out[o++] = '0';
    memcpy(out + o, digits, (size_t) count); o += (size_t) count;
  } else {
    for (i = 0; i < count || i <= exponent; i++) {
      if (i == exponent + 1) out[o++] = '.';
      out[o++] = i < count ? digits[i] : '0';
    }
  }
  out[o] = '\0';
  return 1;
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
