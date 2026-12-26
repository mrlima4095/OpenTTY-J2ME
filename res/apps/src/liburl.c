/* liburl.c - Shared URL parser and percent-encoding (liburl.so).
 *
 * Build:
 *   ./build-elf.sh res/apps/src/liburl.c -shared -T 0x1000 \
 *       res/apps/dist/libstr.so -o res/apps/dist/liburl.so
 */
#include "../../lib/liburl.h"
#include "../../lib/libstr.h"

static int put(char *out, int size, int *n, char c)
{
    if (*n >= size - 1) { return -1; }
    out[(*n)++] = c;
    out[*n] = '\0';
    return 0;
}

static int put_slice(char *out, int size, int *n, const char *a, const char *b)
{
    int len = (int)(b - a);
    if (*n + len >= size) { return -1; }
    memcpy(out + *n, a, (unsigned int)len);
    *n += len;
    out[*n] = '\0';
    return 0;
}

static int copy_slice(char *dst, int size, const char *a, const char *b)
{
    int n = 0;
    if (size <= 0) { return -1; }
    return put_slice(dst, size, &n, a, b);
}

static int is_alpha(char c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

static int is_digit(char c) { return c >= '0' && c <= '9'; }

static int hex_val(char c)
{
    if (c >= '0' && c <= '9') { return c - '0'; }
    if (c >= 'a' && c <= 'f') { return c - 'a' + 10; }
    if (c >= 'A' && c <= 'F') { return c - 'A' + 10; }
    return -1;
}

int url_parse(const char *s, url_t *out)
{
    const char *p, *colon, *auth, *auth_end, *at, *host_start, *host_end, *end;
    int port = 0, has_port = 0;
    if (!s || !out) { return -1; }
    memset(out, 0, sizeof(*out));

    colon = s;
    while (*colon && *colon != ':') {
        if (!is_alpha(*colon) && !is_digit(*colon) && *colon != '+' &&
            *colon != '-' && *colon != '.') { return -1; }
        colon++;
    }
    if (colon == s || !str_startswith(colon, "://")) { return -1; }
    if (copy_slice(out->scheme, (int)sizeof(out->scheme), s, colon) < 0) { return -1; }

    auth = colon + 3;
    auth_end = auth;
    while (*auth_end && *auth_end != '/' && *auth_end != '?' && *auth_end != '#') { auth_end++; }
    end = auth_end;
    while (*end && *end != '?') {
        if (*end == '#') { break; }
        end++;
    }

    at = 0;
    {
        const char *q = auth;
        while (q < auth_end) { if (*q == '@') { at = q; } q++; }
    }
    if (at) {
        if (copy_slice(out->userinfo, (int)sizeof(out->userinfo), auth, at) < 0) { return -1; }
        host_start = at + 1;
    } else {
        host_start = auth;
    }
    host_end = auth_end;

    if (host_start < host_end && *host_start == '[') {
        const char *close = host_start + 1;
        while (close < host_end && *close != ']') { close++; }
        if (close >= host_end) { return -1; }
        if (copy_slice(out->host, (int)sizeof(out->host), host_start + 1, close) < 0) { return -1; }
        host_end = close + 1;
        if (host_end < auth_end && *host_end == ':') { has_port = 1; host_end++; }
    } else {
        const char *sep = 0;
        {
            const char *q = host_start;
            while (q < host_end) { if (*q == ':') { sep = q; } q++; }
        }
        if (sep) {
            host_end = sep;
            has_port = 1;
            sep++;
        }
        if (copy_slice(out->host, (int)sizeof(out->host), host_start, host_end) < 0) { return -1; }
        if (has_port) { host_end = sep; }
    }
    if (!out->host[0]) { return -1; }

    if (has_port) {
        const char *q = host_end;
        if (q == auth_end) { return -1; }
        while (q < auth_end) {
            if (!is_digit(*q)) { return -1; }
            port = port * 10 + (*q - '0');
            if (port > 65535) { return -1; }
            q++;
        }
        out->port = port;
    }

    if (copy_slice(out->path, (int)sizeof(out->path), auth_end, end) < 0) { return -1; }
    if (*end == '?') {
        const char *qstart = end + 1, *qend = qstart;
        while (*qend && *qend != '#') { qend++; }
        if (copy_slice(out->query, (int)sizeof(out->query), qstart, qend) < 0) { return -1; }
        if (*qend == '#') { end = qend; }
    }
    if (*end == '#') {
        const char *frag = end + 1;
        if (copy_slice(out->fragment, (int)sizeof(out->fragment), frag, frag + strlen(frag)) < 0) { return -1; }
    }
    return 0;
}

int url_port(const url_t *u, int fallback)
{
    if (!u || u->port <= 0) { return fallback; }
    return u->port;
}

int url_default_port(const char *scheme)
{
    if (!scheme) { return 0; }
    if (strcasecmp(scheme, "http") == 0 || strcasecmp(scheme, "ws") == 0) { return 80; }
    if (strcasecmp(scheme, "https") == 0 || strcasecmp(scheme, "wss") == 0) { return 443; }
    if (strcasecmp(scheme, "ftp") == 0) { return 21; }
    return 0;
}

static int is_unreserved(char c)
{
    return is_alpha(c) || is_digit(c) || c == '-' || c == '_' || c == '.' || c == '~';
}

int url_encode(const char *s, char *out, int size)
{
    int n = 0;
    if (!s || !out || size <= 0) { return -1; }
    out[0] = '\0';
    while (*s) {
        unsigned char c = (unsigned char)(*s++);
        if (is_unreserved((char)c)) {
            if (put(out, size, &n, (char)c) < 0) { return -1; }
        } else {
            static const char hex[] = "0123456789ABCDEF";
            if (n + 3 >= size) { return -1; }
            out[n++] = '%';
            out[n++] = hex[(c >> 4) & 0x0Fu];
            out[n++] = hex[c & 0x0Fu];
            out[n] = '\0';
        }
    }
    return n;
}

static int decode_core(const char *s, int len, char *out, int size, int plus_space)
{
    int n = 0, i = 0;
    if (!s || !out || size <= 0 || len < 0) { return -1; }
    out[0] = '\0';
    while (i < len) {
        char c = s[i++];
        if (c == '%') {
            int hi, lo;
            if (i + 1 >= len) { return -1; }
            hi = hex_val(s[i]); lo = hex_val(s[i + 1]);
            if (hi < 0 || lo < 0) { return -1; }
            if (put(out, size, &n, (char)((hi << 4) | lo)) < 0) { return -1; }
            i += 2;
        } else if (c == '+' && plus_space) {
            if (put(out, size, &n, ' ') < 0) { return -1; }
        } else {
            if (put(out, size, &n, c) < 0) { return -1; }
        }
    }
    return n;
}

int url_decode(const char *s, char *out, int size)
{
    return s ? decode_core(s, (int)strlen(s), out, size, 0) : -1;
}

int url_decode_form(const char *s, char *out, int size)
{
    return s ? decode_core(s, (int)strlen(s), out, size, 1) : -1;
}

static int slice_eq(const char *a, const char *b, int len)
{
    int i;
    for (i = 0; i < len; i++) {
        if (!a[i] || a[i] != b[i]) { return 0; }
    }
    return 1;
}

int url_query_get(const char *query, const char *key, char *out, int size)
{
    const char *p;
    int klen;
    if (!query || !key || !out || size <= 0) { return -1; }
    klen = (int)strlen(key);
    p = query;
    while (*p) {
        const char *seg = p, *eq = seg, *next;
        while (*p && *p != '&') { p++; }
        next = (*p == '&') ? p + 1 : p;
        while (eq < p && *eq != '=') { eq++; }
        if (eq < p && (int)(eq - seg) == klen && slice_eq(key, seg, klen)) {
            const char *val = eq + 1;
            return decode_core(val, (int)(p - val), out, size, 1) < 0 ? -1 : 1;
        }
        p = next;
    }
    return 0;
}

int url_build(const url_t *u, char *out, int size)
{
    int n = 0;
    char portstr[8];
    if (!u || !out || size <= 0) { return -1; }
    out[0] = '\0';
    if (put_slice(out, size, &n, u->scheme, u->scheme + strlen(u->scheme)) < 0 ||
        put_slice(out, size, &n, "://", "://" + 3) < 0) { return -1; }
    if (u->userinfo[0] &&
        (put_slice(out, size, &n, u->userinfo, u->userinfo + strlen(u->userinfo)) < 0 ||
         put(out, size, &n, '@') < 0)) { return -1; }
    if (put_slice(out, size, &n, u->host, u->host + strlen(u->host)) < 0) { return -1; }
    if (u->port > 0) {
        if (!str_itoa(u->port, portstr, (int)sizeof(portstr)) ||
            put(out, size, &n, ':') < 0 ||
            put_slice(out, size, &n, portstr, portstr + strlen(portstr)) < 0) { return -1; }
    }
    if (u->path[0] && put_slice(out, size, &n, u->path, u->path + strlen(u->path)) < 0) { return -1; }
    if (u->query[0] &&
        (put(out, size, &n, '?') < 0 ||
         put_slice(out, size, &n, u->query, u->query + strlen(u->query)) < 0)) { return -1; }
    if (u->fragment[0] &&
        (put(out, size, &n, '#') < 0 ||
         put_slice(out, size, &n, u->fragment, u->fragment + strlen(u->fragment)) < 0)) { return -1; }
    return n;
}
