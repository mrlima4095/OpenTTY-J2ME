/* libconf.c - Shared INI-style key=value parser (libconf.so).
 *
 * Build:
 *   ./build-elf.sh res/apps/src/libconf.c -shared -T 0x1000 \
 *       res/apps/dist/libstr.so -o res/apps/dist/libconf.so
 *
 * File helpers call the RISC-V syscalls directly (openat/read/write/close) so
 * they behave identically when the library is loaded into any -stdlib program.
 */
#include "../../lib/libconf.h"
#include "../../lib/libstr.h"

#define SYS_OPENAT 56
#define SYS_CLOSE  57
#define SYS_READ   63
#define SYS_WRITE  64
#define AT_FDCWD   (-100)
#define O_RDONLY   0
#define O_WRONLY   1
#define O_CREAT    64
#define O_TRUNC    512

static int sys_openat(const char *path, int flags, int mode)
{
    register int r7 __asm__("a7") = SYS_OPENAT;
    register int r0 __asm__("a0") = AT_FDCWD;
    register const char *r1 __asm__("a1") = path;
    register int r2 __asm__("a2") = flags;
    register int r3 __asm__("a3") = mode;
    __asm__ volatile("ecall" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2), "r"(r3) : "memory");
    return r0;
}

static int sys_read(int fd, void *buf, int count)
{
    register int r7 __asm__("a7") = SYS_READ;
    register int r0 __asm__("a0") = fd;
    register void *r1 __asm__("a1") = buf;
    register int r2 __asm__("a2") = count;
    __asm__ volatile("ecall" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
    return r0;
}

static int sys_write(int fd, const void *buf, int count)
{
    register int r7 __asm__("a7") = SYS_WRITE;
    register int r0 __asm__("a0") = fd;
    register const void *r1 __asm__("a1") = buf;
    register int r2 __asm__("a2") = count;
    __asm__ volatile("ecall" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
    return r0;
}

static int sys_close(int fd)
{
    register int r7 __asm__("a7") = SYS_CLOSE;
    register int r0 __asm__("a0") = fd;
    __asm__ volatile("ecall" : "+r"(r0) : "r"(r7) : "memory");
    return r0;
}

static int is_space(char c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f';
}

/* Copy [a,b) into dst, trimming ASCII whitespace on both sides. */
static void copy_trimmed(const char *a, const char *b, char *dst, int size)
{
    int n;
    if (size <= 0) { dst[0] = '\0'; return; }
    while (a < b && is_space(*a)) { a++; }
    while (b > a && is_space(b[-1])) { b--; }
    n = (int)(b - a);
    if (n >= size) { n = size - 1; }
    memcpy(dst, a, (unsigned int)n);
    dst[n] = '\0';
}

static int same(const char *a, const char *b)
{
    return strcmp(a, b) == 0;
}

static int find_entry(const conf_t *cfg, const char *section, const char *key)
{
    int i;
    for (i = 0; i < cfg->count; i++) {
        if (same(cfg->entries[i].section, section) && same(cfg->entries[i].key, key)) {
            return i;
        }
    }
    return -1;
}

void conf_init(conf_t *cfg)
{
    if (!cfg) { return; }
    memset(cfg, 0, sizeof(*cfg));
}

/* Returns the number of entries now in cfg, or -1 if the table is full.
 * Invalid lines are ignored; a repeated section+key overwrites its value. */
int conf_parse(conf_t *cfg, const char *text)
{
    const char *p = text;
    char section[CONF_KEY_LEN] = "";
    if (!cfg || !text) { return -1; }
    if (cfg->count == 0) { memset(cfg, 0, sizeof(*cfg)); }

    while (*p) {
        const char *line = p, *end, *eq;
        char key[CONF_KEY_LEN], val[CONF_VAL_LEN];
        while (*p && *p != '\n') { p++; }
        end = p;
        if (*p == '\n') { p++; }
        while (line < end && is_space(*line)) { line++; }
        while (end > line && is_space(end[-1])) { end--; }
        if (line == end || *line == '#' || *line == ';') { continue; }

        if (*line == '[') {
            const char *close = end - 1;
            while (close > line && *close != ']') { close--; }
            if (close > line && *close == ']') {
                copy_trimmed(line + 1, close, section, (int)sizeof(section));
            }
            continue;
        }
        eq = line;
        while (eq < end && *eq != '=') { eq++; }
        if (eq == end) { continue; }
        copy_trimmed(line, eq, key, (int)sizeof(key));
        if (!key[0]) { continue; }
        copy_trimmed(eq + 1, end, val, (int)sizeof(val));
        if ((val[0] == '"' || val[0] == '\'') && val[1] &&
            val[strlen(val) - 1] == val[0]) {
            int n = (int)strlen(val);
            memmove(val, val + 1, (unsigned int)(n - 2));
            val[n - 2] = '\0';
        }

        {
            int idx = find_entry(cfg, section, key);
            if (idx >= 0) {
                strcpy(cfg->entries[idx].value, val);
            } else {
                if (cfg->count >= CONF_MAX_ENTRIES) { return -1; }
                strcpy(cfg->entries[cfg->count].section, section);
                strcpy(cfg->entries[cfg->count].key, key);
                strcpy(cfg->entries[cfg->count].value, val);
                cfg->count++;
            }
        }
    }
    return cfg->count;
}

int conf_load(conf_t *cfg, const char *path)
{
    char *buf;
    int fd, n = 0, result;
    if (!cfg || !path) { return -1; }
    buf = (char *)malloc((unsigned int)CONF_MAX_FILE + 1u);
    if (!buf) { return -1; }
    fd = sys_openat(path, O_RDONLY, 0);
    if (fd < 0) { free(buf); return -1; }
    while (n < CONF_MAX_FILE) {
        int got = sys_read(fd, buf + n, CONF_MAX_FILE - n);
        if (got <= 0) { break; }
        n += got;
    }
    sys_close(fd);
    buf[n] = '\0';
    conf_init(cfg);
    result = conf_parse(cfg, buf);
    free(buf);
    return result;
}

static int write_all(int fd, const char *s, int n)
{
    int done = 0;
    while (done < n) {
        int w = sys_write(fd, s + done, n - done);
        if (w <= 0) { return -1; }
        done += w;
    }
    return 0;
}

int conf_save(const conf_t *cfg, const char *path)
{
    int fd, i;
    char line[CONF_KEY_LEN + CONF_VAL_LEN + 8];
    char prev[CONF_KEY_LEN] = "";
    if (!cfg || !path) { return -1; }
    fd = sys_openat(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { return -1; }
    for (i = 0; i < cfg->count; i++) {
        const conf_entry *e = &cfg->entries[i];
        int n;
        if (!same(e->section, prev)) {
            line[0] = '[';
            strcpy(line + 1, e->section);
            strcat(line, "]\n");
            if (write_all(fd, line, (int)strlen(line)) < 0) { sys_close(fd); return -1; }
            strcpy(prev, e->section);
        }
        strcpy(line, e->key);
        strcat(line, "=");
        strcat(line, e->value);
        strcat(line, "\n");
        n = (int)strlen(line);
        if (write_all(fd, line, n) < 0) { sys_close(fd); return -1; }
    }
    sys_close(fd);
    return 0;
}

int conf_has(const conf_t *cfg, const char *section, const char *key)
{
    if (!cfg || !key) { return 0; }
    return find_entry(cfg, section ? section : "", key) >= 0;
}

const char *conf_get(const conf_t *cfg, const char *section, const char *key)
{
    int idx;
    if (!cfg || !key) { return 0; }
    idx = find_entry(cfg, section ? section : "", key);
    return idx >= 0 ? cfg->entries[idx].value : 0;
}

const char *conf_get_default(const conf_t *cfg, const char *section, const char *key, const char *fallback)
{
    const char *v = conf_get(cfg, section, key);
    return v ? v : fallback;
}

int conf_get_int(const conf_t *cfg, const char *section, const char *key, int fallback)
{
    const char *v = conf_get(cfg, section, key);
    return v ? atoi(v) : fallback;
}

int conf_set(conf_t *cfg, const char *section, const char *key, const char *value)
{
    int idx;
    if (!cfg || !key || !value) { return -1; }
    if (!section) { section = ""; }
    idx = find_entry(cfg, section, key);
    if (idx >= 0) {
        strncpy(cfg->entries[idx].value, value, CONF_VAL_LEN - 1);
        cfg->entries[idx].value[CONF_VAL_LEN - 1] = '\0';
        return 0;
    }
    if (cfg->count >= CONF_MAX_ENTRIES) { return -1; }
    strncpy(cfg->entries[cfg->count].section, section, CONF_KEY_LEN - 1);
    cfg->entries[cfg->count].section[CONF_KEY_LEN - 1] = '\0';
    strncpy(cfg->entries[cfg->count].key, key, CONF_KEY_LEN - 1);
    cfg->entries[cfg->count].key[CONF_KEY_LEN - 1] = '\0';
    strncpy(cfg->entries[cfg->count].value, value, CONF_VAL_LEN - 1);
    cfg->entries[cfg->count].value[CONF_VAL_LEN - 1] = '\0';
    cfg->count++;
    return 0;
}

int conf_remove(conf_t *cfg, const char *section, const char *key)
{
    int idx, i;
    if (!cfg || !key) { return 0; }
    idx = find_entry(cfg, section ? section : "", key);
    if (idx < 0) { return 0; }
    for (i = idx; i + 1 < cfg->count; i++) {
        cfg->entries[i] = cfg->entries[i + 1];
    }
    cfg->count--;
    return 1;
}

int conf_count(const conf_t *cfg) { return cfg ? cfg->count : 0; }

const conf_entry *conf_at(const conf_t *cfg, int index)
{
    if (!cfg || index < 0 || index >= cfg->count) { return 0; }
    return &cfg->entries[index];
}
