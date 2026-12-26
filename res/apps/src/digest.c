/* digest.c - Hashes and Base64 utility built on libhash.so.
 *
 * Build:
 *   ./build-elf.sh res/apps/src/digest.c -stdlib \
 *       res/apps/dist/libhash.so res/apps/dist/libstr.so \
 *       -o res/apps/dist/digest
 *
 * Usage:
 *   digest [-u] <-s text | file>       print crc32, adler32, fnv1a, md5, sha1, base64
 *   digest b64enc <-s text | file>     Base64 encode
 *   digest b64dec <-s text | file>     Base64 decode
 *   digest hexdec <hex>                decode a hex string
 */
#include "../../lib/opentty.h"
#include "../../lib/libhash.h"
#include "../../lib/libstr.h"

int opentty_setproc(const char *key, ...);

#define MAX_INPUT 65536

static int text_arg;

static void usage(void)
{
    printf("Usage: digest [-u] <-s text | file>\n");
    printf("       digest <b64enc|b64dec|hexdec> <-s text | file>\n");
}

/* Load literal text or a file into a NUL-terminated heap buffer. */
static unsigned char *load_data(const char *src, int *outlen)
{
    int fd, len = 0, cap = 256;
    unsigned char *buf;
    if (text_arg) {
        len = (int)strlen(src);
        buf = (unsigned char *)malloc((unsigned int)len + 1u);
        if (!buf) { return 0; }
        memcpy(buf, src, (unsigned int)len + 1u);
        *outlen = len;
        return buf;
    }
    fd = open(src, O_RDONLY, 0);
    if (fd < 0) { return 0; }
    buf = (unsigned char *)malloc((unsigned int)cap);
    if (!buf) { close(fd); return 0; }
    while (len < MAX_INPUT) {
        int got;
        if (len + 1 >= cap) {
            int next = cap * 2;
            unsigned char *nb;
            if (next > MAX_INPUT + 1) { next = MAX_INPUT + 1; }
            nb = (unsigned char *)realloc(buf, (unsigned int)next);
            if (!nb) { free(buf); close(fd); return 0; }
            buf = nb; cap = next;
        }
        got = read(fd, buf + len, cap - len - 1);
        if (got <= 0) { break; }
        len += got;
    }
    close(fd);
    buf[len] = '\0';
    *outlen = len;
    return buf;
}

static void print_hash(const unsigned char *data, int len, int upper)
{
    unsigned char md5[16], sha1[20];
    char hex[41], num[16];
    char *enc;

    hash_md5(data, len, md5);
    hash_hex(md5, 16, hex);
    if (upper) { str_toupper(hex); }
    printf("md5     = %s\n", hex);
    hash_sha1(data, len, sha1);
    hash_hex(sha1, 20, hex);
    if (upper) { str_toupper(hex); }
    printf("sha1    = %s\n", hex);

    str_utoa(hash_crc32(data, len), num, (int)sizeof(num));
    printf("crc32   = %s\n", num);
    str_utoa(hash_adler32(data, len), num, (int)sizeof(num));
    printf("adler32 = %s\n", num);
    str_utoa(hash_fnv1a((const char *)data), num, (int)sizeof(num));
    printf("fnv1a   = %s\n", num);

    enc = (char *)malloc((unsigned int)(((len + 2) / 3) * 4 + 1));
    if (enc) {
        hash_base64_encode(data, len, enc);
        printf("base64  = %s\n", enc);
        free(enc);
    }
}

int main(int argc, char **argv)
{
    const char *cmd, *src;
    unsigned char *data;
    int len, upper = 0, pos = 1;
    opentty_setproc("name", "digest");

    if (argc < 2) { usage(); exit(1); }
    if (strcmp(argv[pos], "-u") == 0) { upper = 1; pos++; }
    if (pos >= argc) { usage(); exit(1); }

    cmd = argv[pos++];
    if (strcmp(cmd, "b64enc") != 0 && strcmp(cmd, "b64dec") != 0 &&
        strcmp(cmd, "hexdec") != 0) {
        pos--;
        cmd = "hash";
    }
    if (pos >= argc) { usage(); exit(1); }
    text_arg = (strcmp(argv[pos], "-s") == 0);
    if (text_arg) {
        pos++;
        if (pos >= argc) { usage(); exit(1); }
    }
    src = argv[pos];

    if (strcmp(cmd, "hexdec") == 0) {
        unsigned char *out;
        char hex[129];
        int n;
        if (text_arg) { printf("digest: hexdec expects a hex string\n"); exit(1); }
        out = (unsigned char *)malloc(((unsigned int)strlen(src) / 2u) + 2u);
        if (!out) { printf("digest: out of memory\n"); exit(1); }
        n = hash_from_hex(src, out, (int)strlen(src) / 2 + 1);
        if (n < 0) { printf("digest: invalid hex string\n"); free(out); exit(1); }
        hash_hex(out, n, hex);
        printf("bytes = %d\nhex   = %s\n", n, hex);
        {
            char view[128];
            int i, m = n < 120 ? n : 120;
            for (i = 0; i < m; i++) {
                view[i] = (out[i] >= 32 && out[i] < 127) ? (char)out[i] : '.';
            }
            view[m] = '\0';
            printf("ascii = %s\n", view);
        }
        free(out);
        exit(0);
    }

    data = load_data(src, &len);
    if (!data) { printf("digest: cannot read %s\n", src); exit(1); }

    if (strcmp(cmd, "b64enc") == 0) {
        char *enc = (char *)malloc((unsigned int)(((len + 2) / 3) * 4 + 1));
        if (!enc) { printf("digest: out of memory\n"); free(data); exit(1); }
        hash_base64_encode(data, len, enc);
        printf("%s\n", enc);
        free(enc);
    } else if (strcmp(cmd, "b64dec") == 0) {
        unsigned char *out;
        int n = (int)strlen((const char *)data);
        out = (unsigned char *)malloc((unsigned int)((n / 4 + 1) * 3 + 1));
        if (!out) { printf("digest: out of memory\n"); free(data); exit(1); }
        n = hash_base64_decode((const char *)data, out, (n / 4 + 1) * 3 + 1);
        if (n < 0) { printf("digest: invalid base64 input\n"); free(out); free(data); exit(1); }
        write(1, out, (unsigned int)n);
        if (n == 0 || out[n - 1] != '\n') { write(1, "\n", 1); }
        free(out);
    } else {
        print_hash(data, len, upper);
    }
    free(data);
    exit(0);
    return 0;
}
