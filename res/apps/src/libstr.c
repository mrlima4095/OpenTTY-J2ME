/* libstr.c - Shared string helpers (libstr.so) for OpenTTY C programs.
 *
 * Build:
 *   ./build-elf.sh res/apps/src/libstr.c -shared -T 0x1000 \
 *       -o res/apps/dist/libstr.so
 */
#include "../../lib/libstr.h"

static int is_space(char c)
{
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
}

char *str_ltrim(char *s)
{
    if (!s) { return 0; }
    while (*s && is_space(*s)) { s++; }
    return s;
}

char *str_rtrim(char *s)
{
    int n;
    if (!s) { return 0; }
    n = (int)strlen(s);
    while (n > 0 && is_space(s[n - 1])) { s[--n] = '\0'; }
    return s;
}

char *str_trim(char *s)
{
    return str_rtrim(str_ltrim(s));
}

int str_startswith(const char *s, const char *prefix)
{
    int i;
    if (!s || !prefix) { return 0; }
    for (i = 0; prefix[i]; i++) {
        if (s[i] != prefix[i]) { return 0; }
    }
    return 1;
}

int str_endswith(const char *s, const char *suffix)
{
    int ls, lp;
    if (!s || !suffix) { return 0; }
    ls = (int)strlen(s);
    lp = (int)strlen(suffix);
    if (lp > ls) { return 0; }
    return strcmp(s + ls - lp, suffix) == 0;
}

int str_indexof(const char *s, const char *needle)
{
    int i, n;
    if (!s || !needle || !needle[0]) { return needle && !needle[0] ? 0 : -1; }
    n = (int)strlen(needle);
    for (i = 0; s[i]; i++) {
        int j = 0;
        while (j < n && s[i + j] == needle[j]) { j++; }
        if (j == n) { return i; }
    }
    return -1;
}

/* Splits s in place on sep, replacing each separator with '\0'. At most max
 * fields are returned; any trailing remainder stays in the last field. */
int str_split(char *s, char sep, char **out, int max)
{
    int n = 0;
    char *p = s;
    if (!s || !out || max <= 0) { return 0; }
    out[n++] = p;
    while (*p && n < max) {
        if (*p == sep) {
            *p = '\0';
            out[n++] = ++p;
        } else {
            p++;
        }
    }
    return n;
}

int str_replace_char(char *s, char from, char to)
{
    int n = 0;
    if (!s || from == '\0') { return 0; }
    while (*s) {
        if (*s == from) { *s = to; n++; }
        s++;
    }
    return n;
}

char *str_tolower(char *s)
{
    char *p = s;
    if (!s) { return 0; }
    while (*p) {
        if (*p >= 'A' && *p <= 'Z') { *p = (char)(*p + ('a' - 'A')); }
        p++;
    }
    return s;
}

char *str_toupper(char *s)
{
    char *p = s;
    if (!s) { return 0; }
    while (*p) {
        if (*p >= 'a' && *p <= 'z') { *p = (char)(*p - ('a' - 'A')); }
        p++;
    }
    return s;
}

char *str_utoa(unsigned int value, char *dst, int size)
{
    char tmp[12];
    int n = 0, i;
    if (!dst || size <= 1) { return 0; }
    do {
        tmp[n++] = (char)('0' + (value % 10u));
        value /= 10u;
    } while (value != 0 && n < 11);
    if (n >= size) { return 0; }
    for (i = 0; i < n; i++) { dst[i] = tmp[n - 1 - i]; }
    dst[n] = '\0';
    return dst;
}

char *str_itoa(int value, char *dst, int size)
{
    unsigned int mag;
    int neg = 0;
    if (!dst || size <= 1) { return 0; }
    if (value < 0) {
        neg = 1;
        mag = (unsigned int)(-(value + 1)) + 1u; /* safe for INT_MIN */
    } else {
        mag = (unsigned int)value;
    }
    if (!str_utoa(mag, dst + neg, size - neg)) { return 0; }
    if (neg) { dst[0] = '-'; }
    return dst;
}

char *str_dup_range(const char *s, int start, int len)
{
    int total;
    char *out;
    if (!s || len < 0) { return 0; }
    total = (int)strlen(s);
    if (start < 0) { start = 0; }
    if (start > total) { start = total; }
    if (len > total - start) { len = total - start; }
    out = (char *)malloc((unsigned int)len + 1u);
    if (!out) { return 0; }
    memcpy(out, s + start, (unsigned int)len);
    out[len] = '\0';
    return out;
}
