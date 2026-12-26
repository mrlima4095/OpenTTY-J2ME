#ifndef OPENTTY_LIBCONF_H
#define OPENTTY_LIBCONF_H

#include "opentty.h"

/* Small INI-style key=value parser for OpenTTY C programs (libconf.so).
 *
 * Supports [section] headers, '#' and ';' full-line comments, blank lines,
 * quoted values and global (sectionless) keys. Section and key names are
 * case-sensitive, matching typical /etc/*.conf files. The parsed table stores
 * fixed-size copies, so no per-entry allocation is needed. */

#define CONF_MAX_ENTRIES 48
#define CONF_KEY_LEN     48
#define CONF_VAL_LEN     160
#define CONF_MAX_FILE    16384

typedef struct {
    char section[CONF_KEY_LEN];
    char key[CONF_KEY_LEN];
    char value[CONF_VAL_LEN];
} conf_entry;

typedef struct {
    conf_entry entries[CONF_MAX_ENTRIES];
    int count;
} conf_t;

void conf_init(conf_t *cfg);
int conf_parse(conf_t *cfg, const char *text);
int conf_load(conf_t *cfg, const char *path);
int conf_save(const conf_t *cfg, const char *path);
int conf_has(const conf_t *cfg, const char *section, const char *key);
const char *conf_get(const conf_t *cfg, const char *section, const char *key);
const char *conf_get_default(const conf_t *cfg, const char *section, const char *key, const char *fallback);
int conf_get_int(const conf_t *cfg, const char *section, const char *key, int fallback);
int conf_set(conf_t *cfg, const char *section, const char *key, const char *value);
int conf_remove(conf_t *cfg, const char *section, const char *key);
int conf_count(const conf_t *cfg);
const conf_entry *conf_at(const conf_t *cfg, int index);

#endif
