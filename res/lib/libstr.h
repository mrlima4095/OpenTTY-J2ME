#ifndef OPENTTY_LIBSTR_H
#define OPENTTY_LIBSTR_H

#include "opentty.h"

/* String helpers for OpenTTY C programs (libstr.so).
 *
 * trim/ltrim/rtrim, split, replace_char and the case helpers edit the buffer
 * in place; trim/ltrim return a pointer into that buffer (the caller must keep
 * the original pointer when freeing). str_dup_range allocates with malloc and
 * must be released with free. */

char *str_ltrim(char *s);
char *str_rtrim(char *s);
char *str_trim(char *s);
int str_startswith(const char *s, const char *prefix);
int str_endswith(const char *s, const char *suffix);
int str_indexof(const char *s, const char *needle);
int str_split(char *s, char sep, char **out, int max);
int str_replace_char(char *s, char from, char to);
char *str_tolower(char *s);
char *str_toupper(char *s);
char *str_itoa(int value, char *dst, int size);
char *str_utoa(unsigned int value, char *dst, int size);
char *str_dup_range(const char *s, int start, int len);

#endif
