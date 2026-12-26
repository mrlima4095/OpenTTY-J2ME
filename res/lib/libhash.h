#ifndef OPENTTY_LIBHASH_H
#define OPENTTY_LIBHASH_H

#include "opentty.h"

/* Integer-only hashes and encodings for OpenTTY C programs (libhash.so).
 * No floating point or 64-bit arithmetic: fits the RV32IM guest. Lengths are
 * bounded by the 1 MB guest RAM, so the bit count fits in 32 bits. */

unsigned int hash_crc32(const unsigned char *data, int len);
unsigned int hash_adler32(const unsigned char *data, int len);
unsigned int hash_fnv1a(const char *s);
void hash_md5(const unsigned char *data, int len, unsigned char out[16]);
void hash_sha1(const unsigned char *data, int len, unsigned char out[20]);
void hash_hex(const unsigned char *data, int len, char *out);
int hash_from_hex(const char *hex, unsigned char *out, int max);
void hash_base64_encode(const unsigned char *data, int len, char *out);
int hash_base64_decode(const char *src, unsigned char *out, int max);

#endif
