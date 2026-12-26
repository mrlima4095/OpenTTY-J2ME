/* urltool.c - URL parser and percent-encoding CLI built on liburl.so.
 *
 * Build:
 *   ./build-elf.sh res/apps/src/urltool.c -stdlib \
 *       res/apps/dist/liburl.so res/apps/dist/libstr.so \
 *       -o res/apps/dist/urltool
 *
 * Usage:
 *   urltool parse <url>
 *   urltool query <url> <key>
 *   urltool encode <text> | decode <text> | formdec <text>
 *   urltool defaultport <scheme>
 *   urltool build <scheme> <host> [port] [path] [query] [fragment]
 */
#include "../../lib/opentty.h"
#include "../../lib/liburl.h"
#include "../../lib/libstr.h"

int opentty_setproc(const char *key, ...);

static void usage(void)
{
    printf("Usage: urltool parse <url> | query <url> <key>\n");
    printf("       urltool encode|decode|formdec <text>\n");
    printf("       urltool defaultport <scheme>\n");
    printf("       urltool build <scheme> <host> [port] [path] [query] [fragment]\n");
}

int main(int argc, char **argv)
{
    url_t u;
    char out[512], scheme[URL_SCHEME_LEN];
    const char *cmd;
    int n;
    opentty_setproc("name", "urltool");

    if (argc < 3) { usage(); exit(1); }
    cmd = argv[1];

    if (strcmp(cmd, "parse") == 0) {
        int eff;
        if (url_parse(argv[2], &u) < 0) { printf("urltool: invalid URL\n"); exit(1); }
        eff = url_port(&u, url_default_port(u.scheme));
        printf("scheme    = %s\n", u.scheme);
        printf("userinfo  = %s\n", u.userinfo);
        printf("host      = %s\n", u.host);
        printf("port      = %d\n", u.port);
        printf("eff_port  = %d\n", eff);
        printf("path      = %s\n", u.path);
        printf("query     = %s\n", u.query);
        printf("fragment  = %s\n", u.fragment);
    } else if (strcmp(cmd, "query") == 0) {
        if (argc < 4) { usage(); exit(1); }
        if (url_parse(argv[2], &u) < 0) { printf("urltool: invalid URL\n"); exit(1); }
        n = url_query_get(u.query, argv[3], out, (int)sizeof(out));
        if (n < 0) { printf("urltool: invalid percent-encoding\n"); exit(1); }
        if (n == 0) { printf("urltool: query key '%s' not found\n", argv[3]); exit(1); }
        printf("%s\n", out);
    } else if (strcmp(cmd, "encode") == 0) {
        n = url_encode(argv[2], out, (int)sizeof(out));
        if (n < 0) { printf("urltool: output too long\n"); exit(1); }
        printf("%s\n", out);
    } else if (strcmp(cmd, "decode") == 0 || strcmp(cmd, "formdec") == 0) {
        n = strcmp(cmd, "decode") == 0
            ? url_decode(argv[2], out, (int)sizeof(out))
            : url_decode_form(argv[2], out, (int)sizeof(out));
        if (n < 0) { printf("urltool: invalid percent-encoding\n"); exit(1); }
        printf("%s\n", out);
    } else if (strcmp(cmd, "defaultport") == 0) {
        snprintf(scheme, (size_t)sizeof(scheme), "%s", argv[2]);
        str_tolower(scheme);
        printf("%d\n", url_default_port(scheme));
    } else if (strcmp(cmd, "build") == 0) {
        memset(&u, 0, sizeof(u));
        snprintf(u.scheme, (size_t)sizeof(u.scheme), "%s", argv[2]);
        snprintf(u.host, (size_t)sizeof(u.host), "%s", argv[3]);
        if (argc > 4) { u.port = atoi(argv[4]); }
        if (argc > 5) { snprintf(u.path, (size_t)sizeof(u.path), "%s", argv[5]); }
        if (argc > 6) { snprintf(u.query, (size_t)sizeof(u.query), "%s", argv[6]); }
        if (argc > 7) { snprintf(u.fragment, (size_t)sizeof(u.fragment), "%s", argv[7]); }
        n = url_build(&u, out, (int)sizeof(out));
        if (n < 0) { printf("urltool: URL too long\n"); exit(1); }
        printf("%s\n", out);
    } else {
        printf("urltool: unknown command '%s'\n", cmd);
        usage();
        exit(1);
    }
    exit(0);
    return 0;
}
