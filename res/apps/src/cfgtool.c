/* cfgtool.c - INI-style key=value configuration editor built on libconf.so.
 *
 * Build:
 *   ./build-elf.sh res/apps/src/cfgtool.c -stdlib \
 *       res/apps/dist/libconf.so res/apps/dist/libstr.so \
 *       -o res/apps/dist/cfgtool
 *
 * Sections are optional; without one, keys live in the global section.
 *   cfgtool get <file> <key> | <file> <section> <key>
 *   cfgtool int <file> <key> [fallback]
 *   cfgtool set <file> <key> <value> | <file> <section> <key> <value>
 *   cfgtool remove <file> <key> | <file> <section> <key>
 *   cfgtool list <file> [section]
 *   cfgtool dump <file>
 */
#include "../../lib/opentty.h"
#include "../../lib/libconf.h"
#include "../../lib/libstr.h"

int opentty_setproc(const char *key, ...);

static void usage(void)
{
    printf("Usage: cfgtool <get|int|set|remove|list|dump> <file> [section] [key] [value]\n");
    printf("  get|set|remove accept an optional [section] before <key>\n");
    printf("  int <file> <key> [fallback] prints an integer value\n");
    printf("  list <file> [section] | dump <file>\n");
}

static void clean(char *dst, int size, const char *src)
{
    snprintf(dst, (size_t)size, "%s", src);
    str_trim(dst);
}

static int load_or_fail(conf_t *cfg, const char *path)
{
    int n = conf_load(cfg, path);
    if (n < 0) { printf("cfgtool: cannot read %s\n", path); return 0; }
    return 1;
}

int main(int argc, char **argv)
{
    conf_t cfg;
    char keybuf[CONF_KEY_LEN], secbuf[CONF_KEY_LEN], valbuf[CONF_VAL_LEN];
    const char *cmd, *path, *section = 0, *key = 0, *value = 0;
    const char *fallback = "0";
    int i;
    opentty_setproc("name", "cfgtool");

    if (argc < 3) { usage(); exit(1); }
    cmd = argv[1];
    path = argv[2];
    conf_init(&cfg);

    if (strcmp(cmd, "get") == 0 || strcmp(cmd, "remove") == 0) {
        if (argc == 4) { key = argv[3]; }
        else if (argc == 5) { section = argv[3]; key = argv[4]; }
        else { usage(); exit(1); }
        if (!load_or_fail(&cfg, path)) { exit(1); }
        clean(keybuf, (int)sizeof(keybuf), key);
        if (section) { clean(secbuf, (int)sizeof(secbuf), section); section = secbuf; }
        if (strcmp(cmd, "get") == 0) {
            const char *found = conf_get(&cfg, section, keybuf);
            if (!found) { printf("cfgtool: no such key '%s'\n", keybuf); exit(1); }
            printf("%s\n", found);
        } else {
            printf("%d\n", conf_remove(&cfg, section, keybuf));
            if (conf_save(&cfg, path) < 0) { printf("cfgtool: cannot write %s\n", path); exit(1); }
        }
    } else if (strcmp(cmd, "int") == 0) {
        if (argc == 4) { key = argv[3]; }
        else if (argc == 5) { key = argv[3]; fallback = argv[4]; }
        else { usage(); exit(1); }
        if (!load_or_fail(&cfg, path)) { exit(1); }
        clean(keybuf, (int)sizeof(keybuf), key);
        printf("%d\n", conf_get_int(&cfg, 0, keybuf, atoi(fallback)));
    } else if (strcmp(cmd, "set") == 0) {
        if (argc == 5) { key = argv[3]; value = argv[4]; }
        else if (argc == 6) { section = argv[3]; key = argv[4]; value = argv[5]; }
        else { usage(); exit(1); }
        conf_load(&cfg, path); /* missing file starts a fresh configuration */
        clean(keybuf, (int)sizeof(keybuf), key);
        clean(valbuf, (int)sizeof(valbuf), value);
        if (section) { clean(secbuf, (int)sizeof(secbuf), section); section = secbuf; }
        if (conf_set(&cfg, section, keybuf, valbuf) < 0 ||
            conf_save(&cfg, path) < 0) {
            printf("cfgtool: cannot update %s (table full or write failed)\n", path);
            exit(1);
        }
        printf("ok\n");
    } else if (strcmp(cmd, "list") == 0 || strcmp(cmd, "dump") == 0) {
        if (argc > 4 || (strcmp(cmd, "dump") == 0 && argc != 3)) { usage(); exit(1); }
        if (argc == 4) { clean(secbuf, (int)sizeof(secbuf), argv[3]); section = secbuf; }
        if (!load_or_fail(&cfg, path)) { exit(1); }
        {
            char prev[CONF_KEY_LEN] = "";
            for (i = 0; i < conf_count(&cfg); i++) {
                const conf_entry *e = conf_at(&cfg, i);
                if (section && strcmp(e->section, section) != 0) { continue; }
                if (strcmp(cmd, "dump") == 0) {
                    if (strcmp(e->section, prev) != 0) {
                        printf("[%s]\n", e->section);
                        strcpy(prev, e->section);
                    }
                } else if (e->section[0]) {
                    printf("[%s] ", e->section);
                }
                printf("%s=%s\n", e->key, e->value);
            }
        }
    } else {
        printf("cfgtool: unknown command '%s'\n", cmd);
        usage();
        exit(1);
    }
    exit(0);
    return 0;
}
