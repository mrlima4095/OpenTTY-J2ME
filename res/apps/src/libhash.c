/* libhash.c - Shared integer hashes and encodings (libhash.so).
 *
 * Build:
 *   ./build-elf.sh res/apps/src/libhash.c -shared -T 0x1000 \
 *       -o res/apps/dist/libhash.so
 *
 * CRC32, Adler32, FNV-1a, MD5, SHA-1, hex and Base64, implemented with 32-bit
 * integer operations only (no floating point, no 64-bit libgcc helpers).
 */
#include "../../lib/libhash.h"

static unsigned int rotl(unsigned int x, int n)
{
    return (x << n) | (x >> (32 - n));
}

unsigned int hash_crc32(const unsigned char *data, int len)
{
    unsigned int crc = 0xFFFFFFFFu;
    int i;
    if (!data) { return 0; }
    for (i = 0; i < len; i++) {
        int j;
        crc ^= data[i];
        for (j = 0; j < 8; j++) {
            crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
        }
    }
    return crc ^ 0xFFFFFFFFu;
}

unsigned int hash_adler32(const unsigned char *data, int len)
{
    unsigned int a = 1, b = 0;
    int i;
    if (!data) { return 0; }
    for (i = 0; i < len; i++) {
        a = (a + data[i]) % 65521u;
        b = (b + a) % 65521u;
    }
    return (b << 16) | a;
}

unsigned int hash_fnv1a(const char *s)
{
    unsigned int h = 2166136261u;
    if (!s) { return h; }
    while (*s) {
        h ^= (unsigned char)(*s++);
        h *= 16777619u;
    }
    return h;
}

/* ---------------------------------------------------------------- MD5 --- */

static const unsigned int MD5_K[64] = {
    0xd76aa478u, 0xe8c7b756u, 0x242070dbu, 0xc1bdceeeu,
    0xf57c0fafu, 0x4787c62au, 0xa8304613u, 0xfd469501u,
    0x698098d8u, 0x8b44f7afu, 0xffff5bb1u, 0x895cd7beu,
    0x6b901122u, 0xfd987193u, 0xa679438eu, 0x49b40821u,
    0xf61e2562u, 0xc040b340u, 0x265e5a51u, 0xe9b6c7aau,
    0xd62f105du, 0x02441453u, 0xd8a1e681u, 0xe7d3fbc8u,
    0x21e1cde6u, 0xc33707d6u, 0xf4d50d87u, 0x455a14edu,
    0xa9e3e905u, 0xfcefa3f8u, 0x676f02d9u, 0x8d2a4c8au,
    0xfffa3942u, 0x8771f681u, 0x6d9d6122u, 0xfde5380cu,
    0xa4beea44u, 0x4bdecfa9u, 0xf6bb4b60u, 0xbebfbc70u,
    0x289b7ec6u, 0xeaa127fau, 0xd4ef3085u, 0x04881d05u,
    0xd9d4d039u, 0xe6db99e5u, 0x1fa27cf8u, 0xc4ac5665u,
    0xf4292244u, 0x432aff97u, 0xab9423a7u, 0xfc93a039u,
    0x655b59c3u, 0x8f0ccc92u, 0xffeff47du, 0x85845dd1u,
    0x6fa87e4fu, 0xfe2ce6e0u, 0xa3014314u, 0x4e0811a1u,
    0xf7537e82u, 0xbd3af235u, 0x2ad7d2bbu, 0xeb86d391u
};

static const unsigned char MD5_S[64] = {
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
};

#define MD5_ROUND(f, g) do { \
    unsigned int tmp = d, fv = (f); \
    d = c; c = b; \
    b = b + rotl(a + fv + MD5_K[i] + m[(g)], MD5_S[i]); \
    a = tmp; \
} while (0)

static void md5_block(unsigned int state[4], const unsigned char *blk)
{
    unsigned int m[16], a = state[0], b = state[1], c = state[2], d = state[3];
    int i;
    for (i = 0; i < 16; i++) {
        m[i] = (unsigned int)blk[i * 4] |
               ((unsigned int)blk[i * 4 + 1] << 8) |
               ((unsigned int)blk[i * 4 + 2] << 16) |
               ((unsigned int)blk[i * 4 + 3] << 24);
    }
    for (i = 0; i < 64; i++) {
        if (i < 16)      { MD5_ROUND((b & c) | (~b & d), i); }
        else if (i < 32) { MD5_ROUND((d & b) | (~d & c), (5 * i + 1) & 15); }
        else if (i < 48) { MD5_ROUND(b ^ c ^ d, (3 * i + 5) & 15); }
        else             { MD5_ROUND(c ^ (b | ~d), (7 * i) & 15); }
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
}

void hash_md5(const unsigned char *data, int len, unsigned char out[16])
{
    unsigned int state[4] = { 0x67452301u, 0xefcdab89u, 0x98badcfeu, 0x10325476u };
    int pad = (55 - len) & 63, total = len + 1 + pad + 8;
    unsigned char *buf;
    int off, i;
    if (!data || len < 0 || !out) { return; }
    buf = (unsigned char *)malloc((unsigned int)total);
    if (!buf) { return; }
    memcpy(buf, data, (unsigned int)len);
    buf[len] = 0x80;
    memset(buf + len + 1, 0, (unsigned int)(pad + 8));
    {
        unsigned int bits = (unsigned int)len * 8u;
        for (i = 0; i < 4; i++) { buf[total - 8 + i] = (unsigned char)((bits >> (i * 8)) & 0xFFu); }
    }
    for (off = 0; off < total; off += 64) { md5_block(state, buf + off); }
    free(buf);
    for (i = 0; i < 4; i++) {
        out[i * 4]     = (unsigned char)(state[i] & 0xFFu);
        out[i * 4 + 1] = (unsigned char)((state[i] >> 8) & 0xFFu);
        out[i * 4 + 2] = (unsigned char)((state[i] >> 16) & 0xFFu);
        out[i * 4 + 3] = (unsigned char)((state[i] >> 24) & 0xFFu);
    }
}

/* -------------------------------------------------------------- SHA-1 --- */

static void sha1_block(unsigned int state[5], const unsigned char *blk)
{
    unsigned int w[80];
    unsigned int a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
    int i;
    for (i = 0; i < 16; i++) {
        w[i] = ((unsigned int)blk[i * 4] << 24) |
               ((unsigned int)blk[i * 4 + 1] << 16) |
               ((unsigned int)blk[i * 4 + 2] << 8) |
               (unsigned int)blk[i * 4 + 3];
    }
    for (i = 16; i < 80; i++) {
        w[i] = rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    for (i = 0; i < 80; i++) {
        unsigned int k, f, t;
        if (i < 20)      { f = (b & c) | (~b & d); k = 0x5A827999u; }
        else if (i < 40) { f = b ^ c ^ d;          k = 0x6ED9EBA1u; }
        else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDCu; }
        else             { f = b ^ c ^ d;          k = 0xCA62C1D6u; }
        t = rotl(a, 5) + f + e + k + w[i];
        e = d; d = c; c = rotl(b, 30); b = a; a = t;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d; state[4] += e;
}

void hash_sha1(const unsigned char *data, int len, unsigned char out[20])
{
    unsigned int state[5] = { 0x67452301u, 0xefcdab89u, 0x98badcfeu, 0x10325476u, 0xc3d2e1f0u };
    int pad = (55 - len) & 63, total = len + 1 + pad + 8;
    unsigned char *buf;
    int off, i;
    if (!data || len < 0 || !out) { return; }
    buf = (unsigned char *)malloc((unsigned int)total);
    if (!buf) { return; }
    memcpy(buf, data, (unsigned int)len);
    buf[len] = 0x80;
    memset(buf + len + 1, 0, (unsigned int)(pad + 8));
    {
        unsigned int bits = (unsigned int)len * 8u;
        buf[total - 8] = buf[total - 7] = buf[total - 6] = buf[total - 5] = 0;
        buf[total - 4] = (unsigned char)((bits >> 24) & 0xFFu);
        buf[total - 3] = (unsigned char)((bits >> 16) & 0xFFu);
        buf[total - 2] = (unsigned char)((bits >> 8) & 0xFFu);
        buf[total - 1] = (unsigned char)(bits & 0xFFu);
    }
    for (off = 0; off < total; off += 64) { sha1_block(state, buf + off); }
    free(buf);
    for (i = 0; i < 5; i++) {
        out[i * 4]     = (unsigned char)((state[i] >> 24) & 0xFFu);
        out[i * 4 + 1] = (unsigned char)((state[i] >> 16) & 0xFFu);
        out[i * 4 + 2] = (unsigned char)((state[i] >> 8) & 0xFFu);
        out[i * 4 + 3] = (unsigned char)(state[i] & 0xFFu);
    }
}

/* -------------------------------------------------------- hex / base64 --- */

static int hex_val(char c)
{
    if (c >= '0' && c <= '9') { return c - '0'; }
    if (c >= 'a' && c <= 'f') { return c - 'a' + 10; }
    if (c >= 'A' && c <= 'F') { return c - 'A' + 10; }
    return -1;
}

void hash_hex(const unsigned char *data, int len, char *out)
{
    static const char digits[] = "0123456789abcdef";
    int i;
    if (!data || !out) { return; }
    for (i = 0; i < len; i++) {
        out[i * 2]     = digits[(data[i] >> 4) & 0x0Fu];
        out[i * 2 + 1] = digits[data[i] & 0x0Fu];
    }
    out[len * 2] = '\0';
}

int hash_from_hex(const char *hex, unsigned char *out, int max)
{
    int n = 0, hi, lo;
    if (!hex || !out || max < 0) { return -1; }
    while (hex[0] && hex[1]) {
        if (hex[0] == ' ' || hex[0] == '\t' || hex[0] == '\r' || hex[0] == '\n') { hex++; continue; }
        hi = hex_val(hex[0]); lo = hex_val(hex[1]);
        if (hi < 0 || lo < 0) { return -1; }
        if (n >= max) { return -1; }
        out[n++] = (unsigned char)((hi << 4) | lo);
        hex += 2;
        while (*hex == ' ' || *hex == '\t' || *hex == '\r' || *hex == '\n') { hex++; }
    }
    if (hex[0]) { return -1; }
    return n;
}

void hash_base64_encode(const unsigned char *data, int len, char *out)
{
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    int i, n = 0;
    if (!data || !out) { return; }
    for (i = 0; i < len; i += 3) {
        unsigned int v = (unsigned int)data[i] << 16;
        if (i + 1 < len) { v |= (unsigned int)data[i + 1] << 8; }
        if (i + 2 < len) { v |= (unsigned int)data[i + 2]; }
        out[n++] = alphabet[(v >> 18) & 63u];
        out[n++] = alphabet[(v >> 12) & 63u];
        out[n++] = (i + 1 < len) ? alphabet[(v >> 6) & 63u] : '=';
        out[n++] = (i + 2 < len) ? alphabet[v & 63u] : '=';
    }
    out[n] = '\0';
}

static int b64_val(char c)
{
    if (c >= 'A' && c <= 'Z') { return c - 'A'; }
    if (c >= 'a' && c <= 'z') { return c - 'a' + 26; }
    if (c >= '0' && c <= '9') { return c - '0' + 52; }
    if (c == '+') { return 62; }
    if (c == '/') { return 63; }
    return -1;
}

static int is_ws(char c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

int hash_base64_decode(const char *src, unsigned char *out, int max)
{
    int vals[4], got = 0, n = 0, pad = 0;
    if (!src || !out || max < 0) { return -1; }
    while (*src) {
        if (*src == '=') { break; }
        if (is_ws(*src)) { src++; continue; }
        vals[got++] = b64_val(*src++);
        if (got < 4) { continue; }
        if (vals[0] < 0 || vals[1] < 0 || vals[2] < 0 || vals[3] < 0) { return -1; }
        if (n + 3 > max) { return -1; }
        out[n++] = (unsigned char)((vals[0] << 2) | (vals[1] >> 4));
        out[n++] = (unsigned char)((vals[1] << 4) | (vals[2] >> 2));
        out[n++] = (unsigned char)((vals[2] << 6) | vals[3]);
        got = 0;
    }
    if (got) {
        if (got < 2 || vals[0] < 0 || vals[1] < 0) { return -1; }
        if (n + 1 > max) { return -1; }
        out[n++] = (unsigned char)((vals[0] << 2) | (vals[1] >> 4));
        if (got == 3) {
            if (vals[2] < 0) { return -1; }
            if (n + 1 > max) { return -1; }
            out[n++] = (unsigned char)((vals[1] << 4) | (vals[2] >> 2));
        }
    }
    while (*src) {
        if (*src == '=') { pad++; }
        else if (!is_ws(*src)) { return -1; }
        src++;
    }
    if (pad > 2) { return -1; }
    return n;
}
