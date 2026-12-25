#ifndef OPENTTY_H
#define OPENTTY_H

/* OpenTTY constants for c4 and c4cc programs. Function calls are resolved by
 * the guest runtime (res/lib/libc.s + src/ELF.java); include this header to get
 * the O_*/AF_INET/socket constants and enable the opentty_* library calls in
 * c4cc. */

#define O_RDONLY    0
#define O_WRONLY    1
#define O_RDWR      2
#define O_CREAT     64
#define O_TRUNC     512
#define O_APPEND    1024
#define O_DIRECTORY 0x10000

#define AF_INET       2
#define SOCK_STREAM   1
#define SOCK_DGRAM    2
#define IPPROTO_TCP   6
#define IPPROTO_UDP   17
#define SOL_SOCKET    1
#define SO_REUSEADDR  2

#endif
