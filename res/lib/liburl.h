#ifndef OPENTTY_LIBURL_H
#define OPENTTY_LIBURL_H

#include "opentty.h"

/* URL parsing and percent-encoding helpers for OpenTTY C programs (liburl.so).
 * url_parse accepts absolute URLs with a scheme (scheme://host...). All string
 * fields are fixed-size NUL-terminated copies; port is 0 when unspecified. */

#define URL_SCHEME_LEN   16
#define URL_USERINFO_LEN 64
#define URL_HOST_LEN     128
#define URL_PATH_LEN     256
#define URL_QUERY_LEN    256
#define URL_FRAGMENT_LEN 128

typedef struct {
    char scheme[URL_SCHEME_LEN];
    char userinfo[URL_USERINFO_LEN];
    char host[URL_HOST_LEN];
    int port;
    char path[URL_PATH_LEN];
    char query[URL_QUERY_LEN];
    char fragment[URL_FRAGMENT_LEN];
} url_t;

int url_parse(const char *s, url_t *out);
int url_port(const url_t *u, int fallback);
int url_default_port(const char *scheme);
int url_encode(const char *s, char *out, int size);
int url_decode(const char *s, char *out, int size);
int url_decode_form(const char *s, char *out, int size);
int url_query_get(const char *query, const char *key, char *out, int size);
int url_build(const url_t *u, char *out, int size);

#endif
