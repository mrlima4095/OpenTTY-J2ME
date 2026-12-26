/* strtool.c - String utility CLI built on libstr.so.
 *
 * Build:
 *   ./build-elf.sh res/apps/src/strtool.c -stdlib \
 *       res/apps/dist/libstr.so -o res/apps/dist/strtool
 *
 * Usage:
 *   strtool <trim|ltrim|rtrim|lower|upper> <text|--file path>
 *   strtool <startswith|endswith|indexof|split|replace> <text|--file path> <arg>
 *   strtool replace <text|--file path> <from> <to>
 *   strtool range <text> <start> <length>
 *   strtool <itoa|utoa> <integer>
 */
#include "../../lib/opentty.h"
#include "../../lib/libstr.h"

int opentty_setproc(const char *key, ...);

#define MAX_INPUT 32768

static void usage(void)
{
    printf("Usage: strtool <cmd> <text|--file path> [args]\n");
    printf("  trim ltrim rtrim lower upper\n");
    printf("  startswith <prefix> | endswith <suffix> | indexof <needle>\n");
    printf("  split <sep> | replace <from> <to> | range <start> <length>\n");
    printf("  itoa <int> | utoa <uint>\n");
}

/* Read a whole file into a NUL-terminated heap buffer, or duplicate argv text. */
static char *load_text(const char *src, int is_file)
{
    int fd, len = 0, cap = 256;
    char *buf;
    if (!is_file) {
        int n = (int)strlen(src);
        buf = (char *)malloc((unsigned int)n + 1u);
        if (!buf) { return 0; }
        memcpy(buf, src, (unsigned int)n + 1u);
        return buf;
    }
    fd = open(src, O_RDONLY, 0);
    if (fd < 0) { return 0; }
    buf = (char *)malloc((unsigned int)cap);
    if (!buf) { close(fd); return 0; }
    while (len < MAX_INPUT) {
        int got;
        if (len + 1 >= cap) {
            int next = cap * 2;
            char *nb;
            if (next > MAX_INPUT + 1) { next = MAX_INPUT + 1; }
            nb = (char *)realloc(buf, (unsigned int)next);
            if (!nb) { free(buf); close(fd); return 0; }
            buf = nb; cap = next;
        }
        got = read(fd, buf + len, cap - len - 1);
        if (got <= 0) { break; }
        len += got;
    }
    close(fd);
    buf[len] = '\0';
    return buf;
}

int main(int argc, char **argv)
{
    const char *cmd, *src;
    char *text, *tmp;
    int is_file;
    opentty_setproc("name", "strtool");

    if (argc < 3) { usage(); exit(1); }
    cmd = argv[1];
    src = argv[2];
    is_file = strcmp(src, "--file") == 0;
    if (is_file) {
        if (argc < 4) { usage(); exit(1); }
        src = argv[3];
    }

    if (strcmp(cmd, "itoa") == 0 && !is_file) {
        char out[32];
        if (!str_itoa(atoi(src), out, (int)sizeof(out))) { printf("strtool: invalid integer\n"); exit(1); }
        printf("%s\n", out);
        exit(0);
    }
    if (strcmp(cmd, "utoa") == 0 && !is_file) {
        char out[32];
        if (!str_utoa((unsigned int)strtoul(src, 0, 10), out, (int)sizeof(out))) {
            printf("strtool: invalid integer\n"); exit(1);
        }
        printf("%s\n", out);
        exit(0);
    }

    text = load_text(src, is_file);
    if (!text) { printf("strtool: cannot read %s\n", src); exit(1); }

    if (strcmp(cmd, "trim") == 0) {
        printf("%s\n", str_trim(text));
    } else if (strcmp(cmd, "ltrim") == 0) {
        printf("%s\n", str_ltrim(text));
    } else if (strcmp(cmd, "rtrim") == 0) {
        printf("%s\n", str_rtrim(text));
    } else if (strcmp(cmd, "lower") == 0) {
        printf("%s\n", str_tolower(text));
    } else if (strcmp(cmd, "upper") == 0) {
        printf("%s\n", str_toupper(text));
    } else if (strcmp(cmd, "startswith") == 0) {
        if (argc < 4) { usage(); free(text); exit(1); }
        printf("%d\n", str_startswith(text, argv[3]));
    } else if (strcmp(cmd, "endswith") == 0) {
        if (argc < 4) { usage(); free(text); exit(1); }
        printf("%d\n", str_endswith(text, argv[3]));
    } else if (strcmp(cmd, "indexof") == 0) {
        if (argc < 4) { usage(); free(text); exit(1); }
        printf("%d\n", str_indexof(text, argv[3]));
    } else if (strcmp(cmd, "split") == 0) {
        char *parts[64];
        int n, i;
        if (argc < 4 || argv[3][0] == '\0' || argv[3][1] != '\0') {
            printf("strtool: split needs a single separator char\n");
            free(text); exit(1);
        }
        n = str_split(text, argv[3][0], parts, 64);
        for (i = 0; i < n; i++) { printf("%d: [%s]\n", i, parts[i]); }
    } else if (strcmp(cmd, "replace") == 0) {
        if (argc < 5 || argv[3][0] == '\0' || argv[3][1] != '\0' ||
            argv[4][0] == '\0' || argv[4][1] != '\0') {
            printf("strtool: replace needs two single chars\n");
            free(text); exit(1);
        }
        printf("%d\n", str_replace_char(text, argv[3][0], argv[4][0]));
        printf("%s\n", text);
    } else if (strcmp(cmd, "range") == 0) {
        int a, b;
        if (argc < 5) { usage(); free(text); exit(1); }
        a = atoi(argv[3]); b = atoi(argv[4]);
        tmp = str_dup_range(text, a, b);
        if (!tmp) { printf("strtool: invalid range\n"); free(text); exit(1); }
        printf("%s\n", tmp);
        free(tmp);
    } else {
        printf("strtool: unknown command '%s'\n", cmd);
        usage();
        free(text);
        exit(1);
    }
    free(text);
    exit(0);
    return 0;
}
