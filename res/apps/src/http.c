/* Build: ./build-elf.sh res/apps/src/http.c -stdlib -o res/apps/dist/http */
#include "../../lib/opentty.h"

static void usage(void) {
    puts("usage: http [-X METHOD] [-d BODY] [-o PATH] [-i] URL");
    puts("  -X METHOD  request method (default GET)");
    puts("  -d BODY    request body (POST/PUT/PATCH/...)");
    puts("  -o PATH    save the response body to an OpenTTY path");
    puts("  -i         print the HTTP status before the body");
}

static int response_status(void) {
    char code[16];
    int len = opentty_getprop("/http.status", code, sizeof(code));
    return len > 0 ? atoi(code) : 0;
}

int main(int argc, char **argv) {
    const char *method = "GET", *body = 0, *dest = 0, *url = 0;
    int body_len = 0, headers = 0, i, n, status;
    char buf[4096];

    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-X") == 0 && i + 1 < argc) { method = argv[++i]; }
        else if (strcmp(argv[i], "-d") == 0 && i + 1 < argc) { body = argv[++i]; body_len = strlen(body); }
        else if (strcmp(argv[i], "-o") == 0 && i + 1 < argc) { dest = argv[++i]; }
        else if (strcmp(argv[i], "-i") == 0) { headers = 1; }
        else if (argv[i][0] == '-') { printf("http: unknown option %s\n", argv[i]); usage(); return 2; }
        else { url = argv[i]; }
    }
    if (url == 0) { usage(); return 2; }

    buf[0] = 0;
    n = opentty_http(method, url, body, body_len, dest, buf, sizeof(buf));
    if (n < 0) { printf("http: request failed (%d)\n", n); return 6; }
    status = response_status();
    if (headers) { printf("HTTP %d\n", status); }
    if (dest != 0) { printf("http: saved %d bytes to %s (HTTP %d)\n", n, dest, status); }
    else { printf("%s", buf); if (headers) { puts(""); } }
    return (status >= 200 && status < 300) ? 0 : 1;
}
