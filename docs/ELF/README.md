# C and RISC-V ELF Development

OpenTTY runs small native RISC-V programs in `src/ELF.java`. This guide covers
the target, build process, C libraries, LCDUI, shared objects, and packaging.
It describes an OpenTTY guest ABI, not Linux, glibc, newlib, or generic RISC-V.

## Contents

- [Target](#target)
- [Quick start](#quick-start)
- [Build script](#build-script)
- [C runtime rules](#c-runtime-rules)
- [OpenTTY C library](#opentty-c-library)
- [Files and console I/O](#files-and-console-io)
- [Processes and environment](#processes-and-environment)
- [LCDUI applications](#lcdui-applications)
- [Dynamic libraries](#dynamic-libraries)
- [Assembly and raw syscalls](#assembly-and-raw-syscalls)
- [On-device compiler](#on-device-compiler)
- [Packaging](#packaging)
- [Testing and troubleshooting](#testing-and-troubleshooting)

## Target

OpenTTY accepts:

- ELF32, little-endian, `EM_RISCV` (`243`).
- `ET_EXEC` applications and `ET_DYN` shared objects.
- RV32I plus the M extension (`-march=rv32im -mabi=ilp32`), or RV32IMFD with
  `-fp` (`-march=rv32imfd -mabi=ilp32`) for single/double floating point.
- Executable entry addresses below `0x100000`; total guest memory is 1 MiB.

Do not target ARM, x86, RVC/compressed instructions, atomics,

The runtime starts a normal C entry point:

```c
int main(int argc, char **argv)
{
    return 0;
}
```

`argv[0]` is the program path and `argv[argc]` is null. `envp` follows the
`argv` terminator on the initial stack. Returning from `main` exits with that
status.

Two project runtimes exist:

| Option | Runtime | Use |
| --- | --- | --- |
| `-stdlib` | `res/lib/libc.s` | Recommended for new C code. Provides startup and wrappers for OpenTTY libraries. |
| `-lib` | `res/lib/lib32.s` | Legacy full assembly runtime. Keep it for existing code whose symbols or behavior require it. |

`-stdlib` and `-lib` cannot be combined.

## Quick start

Install a RISC-V GNU toolchain. On Debian/Ubuntu:

```sh
sudo apt install gcc-riscv64-unknown-elf binutils-riscv64-unknown-elf
```

`build-elf.sh` also recognizes `riscv64-unknown-linux-gnu-`,
`riscv64-linux-gnu-`, and `riscv32-unknown-elf-`. Set `CROSS` if needed:

```sh
CROSS=riscv64-unknown-elf- ./build-elf.sh res/apps/src/hello.c -stdlib \
  -o res/apps/dist/hello
```

Keep project sources under `res/apps/src/` so the supplied headers can be
included relatively:

```c
/* res/apps/src/hello.c */
#include "../../lib/opentty.h"

int main(int argc, char **argv)
{
    printf("Hello from OpenTTY, pid=%d\n", getpid());
    if (argc > 1) printf("Argument: %s\n", argv[1]);
    return 0;
}
```

Build it from the repository root:

```sh
./build-elf.sh res/apps/src/hello.c -stdlib -o res/apps/dist/hello
```

The script validates ELF class, byte order, type, machine, and entry address.
Copy the result to `/bin/` on the device, or package it as described below.

## Build script

```text
./build-elf.sh input.c -stdlib -o output
```

| Option | Meaning |
| --- | --- |
| `-o <file>` | Output filename. Default: first source basename. |
| `-T <addr>` | Start `.text` at an address. Default: `0x10000` for executables and `0x20000` for shared objects. |
| `-fp` | Enable RV32F/D instructions (`-march=rv32imfd`); keep `-mabi=ilp32`. |
| `-stdlib` | Link `res/lib/libc.s`; use for most C programs. |
| `-lib` | Link legacy `res/lib/lib32.s`. |
| `-shared` | Produce an `ET_DYN` shared object. |
| `-entry <symbol>` | Executable entry symbol; default `_start`. Keep it for ordinary `main` programs. |
| `-keep` | Keep intermediate objects beside the output. |

The script compiles C using `-march=rv32im -mabi=ilp32 -nostdlib -static` and
`-fno-builtin` (or `rv32imfd` with `-fp`). It does not accept arbitrary compiler
flags or include paths.
For external projects, copy `opentty.h` and `lcdui.h` into the source tree.

Multiple C or assembly sources can be compiled together:

```sh
./build-elf.sh res/apps/src/otp_main.c res/apps/src/otp_compress.c \
  res/apps/src/otp_decompress.c -stdlib -o res/apps/dist/otp
```

## C runtime rules

There is no host C library. Do not include `<stdio.h>`, `<stdlib.h>`,
`<string.h>`, `<unistd.h>`, `<errno.h>`, or other system headers. Include:

```c
#include "../../lib/opentty.h"
```

- `int`, `long`, and pointers are 32-bit (`ilp32`).
- `long long` is supported by the supplied RV32 runtime helpers.
- Integer multiplication, division, and remainder are supported.
- `float` and `double` require `-fp` (RV32F/D instructions, emulated with Java
  `Float`/`Double`; rounding mode defaults to round-to-nearest-even). Pass
  doubles through memory (`fld`/`fsd`) rather than FP register pairs when
  mixing 32-bit integer ABI calls, since the ABI stays `ilp32` even with `-fp`.
  `%f`, `%e`, and `%g` in `printf`/`sprintf`/`snprintf` read a 64-bit double
  argument and format it (default precision 6); `nan` and `inf` are printed as
  `nan`/`inf`. Binaries built without `-fp` run unchanged.
- Code, data, stack, heap, and loaded libraries share 1 MiB of guest RAM.
- `malloc` is first-fit with splitting; `free` merges neighbouring blocks and
  returns a trailing block to the bump region, so mixed-size churn is safe.
  `realloc` shrinks and grows in place when the neighbour allows it.
- `read(0, ...)` currently returns zero bytes. Use arguments, files, or LCDUI
  fields for user input.

`-stdlib` supplies `_start`, which calls `main` and exits when it returns.

## OpenTTY C library

`res/lib/opentty.h` is the public C API. `res/lib/libc.s` turns these calls into
private OpenTTY library syscalls implemented by `src/ELF.java`; a `-stdlib`
binary cannot run directly on Linux, QEMU user mode, or a hardware board.

### Strings and memory

```c
int strlen(const char *s);
char *strcpy(char *dst, const char *src);
char *strncpy(char *dst, const char *src, size_t n);
int strcmp(const char *a, const char *b);
int strncmp(const char *a, const char *b, size_t n);
char *strcat(char *dst, const char *src);
char *strncat(char *dst, const char *src, size_t n);
char *strchr(const char *s, int c);
char *strrchr(const char *s, int c);
char *strstr(const char *haystack, const char *needle);
int strcasecmp(const char *a, const char *b);
int strncasecmp(const char *a, const char *b, size_t n);
char *strdup(const char *s);
long strtol(const char *s, char **endptr, int base);
unsigned long strtoul(const char *s, char **endptr, int base);
void *memcpy(void *dst, const void *src, size_t n);
void *memmove(void *dst, const void *src, size_t n);
void *memset(void *dst, int c, size_t n);
int memcmp(const void *a, const void *b, size_t n);
void *memchr(const void *s, int c, size_t n);
void qsort(void *base, int nmemb, int size,
           int (*compare)(const void *, const void *));
void *bsearch(const void *key, const void *base, int nmemb, int size,
              int (*compare)(const void *, const void *));
```

`strcpy`, `strcat`, and `sprintf` do not know destination capacity. Allocate
enough space yourself; prefer `snprintf` for bounded formatting.

`strtol`/`strtoul` accept `base` 0 (auto `0x`/`0` prefixes) or 2..36, skip
leading whitespace, honour a sign, and store the stop address in `*endptr`.
Out-of-range values saturate, because this ABI has no `errno`.

`qsort` and `bsearch` are implemented in `res/lib/libc.s` and call the
comparator back in guest code. `qsort` is a stable insertion sort (O(n^2) worst
case), which suits the small arrays that fit in 1 MiB of guest RAM; `bsearch`
needs the array sorted by the same comparator.

### Conversion, output, and heap

```c
int atoi(const char *s);
int abs(int value);
int toupper(int c);
int tolower(int c);
int putchar(int c);
int puts(const char *s);
int printf(const char *format, ...);
int sprintf(char *dst, const char *format, ...);
int snprintf(char *dst, size_t size, const char *format, ...);
void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *ptr, size_t size);
void free(void *ptr);
int getpid(void);
int getuid(void);
void exit(int status);
void _exit(int status);
void abort(void);
```

Formatting supports `%s`, `%c`, `%d`, `%i`, `%u`, `%x`, `%X`, `%o`, `%p`, and
`%%`. `h` and `l` are accepted for 32-bit values; `ll` reads a 64-bit integer.
Flags, width, and precision are parsed but ignored. `puts` appends a newline;
`printf` does not.

```c
char text[48];
snprintf(text, sizeof(text), "pid=%d hex=%08x", getpid(), 0x2a);
puts(text);
```

Always check allocations:

```c
char *copy = strdup("OpenTTY");
if (copy == 0) return 1;
puts(copy);
free(copy);
```

## Files and console I/O

The standard runtime exposes a small OpenTTY file ABI:

```c
int read(int fd, void *buf, size_t count);
int write(int fd, const void *buf, size_t count);
int open(const char *path, int flags, int mode);
int close(int fd);
int brk(void *address);
```

Use `O_RDONLY`, `O_WRONLY`, `O_RDWR`, `O_CREAT`, `O_TRUNC`, `O_APPEND`, and
`O_DIRECTORY` from `opentty.h`. Paths are OpenTTY VFS paths and normal VFS
permissions and chroot redirection apply. Check negative results; this ABI does
not provide portable `errno` details.

When opening a directory with `O_DIRECTORY`, trailing slashes are accepted and
ignored (`/bin` and `/bin/` are the same), and `.`/`..` resolve against the
process `PWD`. The directory is always reported as `<path>/` (trailing slash
normalized).

```c
#include "../../lib/opentty.h"

int main(void)
{
    const char text[] = "saved by OpenTTY\n";
    int fd = open("/home/note.txt", O_CREAT | O_WRONLY | O_TRUNC, 0644);
    int written;
    if (fd < 0) return 1;
    written = write(fd, text, sizeof(text) - 1);
    close(fd);
    return written == sizeof(text) - 1 ? 0 : 1;
}
```

Descriptors `1` and `2` are console output. `write(1, data, size)` is the
low-level alternative to `printf`.

## Processes and environment

```c
int opentty_spawn(const char *path, int *pid_out);
int opentty_waitpid(int pid, int *status_out);
int opentty_shell(const char *command);
int opentty_getenv(const char *key, char *buffer, size_t size);
int opentty_expand_env(const char *text, char *buffer, size_t size);
int opentty_copy(const char *src, const char *dest);
int opentty_getprop(const char *key, char *buffer, int size);
```

`opentty_spawn` starts a Lua or ELF program asynchronously. On success it
returns the child PID and writes it to `pid_out`. `opentty_waitpid` returns the
reaped PID on success, `-11` while running, `-3` for an unknown PID, and `-13`
when the target is not the caller's child.

```c
int child, status;
if (opentty_spawn("/bin/other-app", &child) > 0) {
    while (opentty_waitpid(child, &status) == -11) { }
    printf("child exited with %d\n", status);
}
```

`opentty_shell("ls /bin")` delegates to the configured OpenTTY shell.
`opentty_getenv` reads values such as `USER`, `PWD`, and `ROOT` into a caller
buffer; `opentty_expand_env` expands `$NAME` references into another buffer.
`getuid()` returns the process user id used by VFS permission checks.

`opentty_copy(src, dest)` copies a VFS path to another VFS path, like the
path-to-path form of Lua's `io.copy`. It returns `0` on success, `127` when the
source does not exist, and a negative value on error.

`opentty_getprop` reads a property into a caller buffer and returns its length,
or `-1` when unset. Keys without a leading `/` read MIDlet/JAD properties, while
a key such as `/microedition.platform` reads the corresponding Java system
property.

```c
char value[64];
int len = opentty_getprop("MIDlet-Version", value, sizeof(value));
printf("version=%d:%s\n", len, len < 0 ? "" : value);
```

## LCDUI applications

ELF programs can create MIDP LCDUI forms, lists, text boxes, alerts, and
commands. Include:

```c
#include "../../lib/opentty.h"
#include "../../lib/lcdui.h"
```

The UI uses positive integer handles, not Java object pointers. Build UI apps
with `-stdlib`. Its public functions are:

```c
/* screens */
int lcdui_new(int kind, const char *title, const char *content, int mode);
int lcdui_alert(const char *title, const char *text, int type, int timeout);
int lcdui_show_alert(int alert, int next);
int lcdui_set_title(int screen, const char *title);
int lcdui_set_ticker(int screen, const char *text);
int lcdui_display(int screen);
int lcdui_get_current(void);
int lcdui_vibrate(int millis);

/* form items */
int lcdui_append_text(int form, const char *label, const char *text);
int lcdui_append_field(int form, const char *label, const char *value,
                       int max_length, int mode);
int lcdui_append_gauge(int form, const char *label, int interactive,
                       int max_value, int value);
int lcdui_append_spacer(int form, int width, int height);
int lcdui_append_image(int form, const char *path);
int lcdui_append_choice(int form, const char *label, int mode);
int lcdui_append_button(int form, const char *label);
int lcdui_set_text(int item, const char *text);
int lcdui_get_text(int item, char *buffer, int size);
int lcdui_set_label(int item, const char *label);
int lcdui_get_label(int item, char *buffer, int size);
int lcdui_set_font(int item, const char *style);
int lcdui_set_layout(int item, int layout);

/* lists, gauges, choice groups */
int lcdui_list_append(int list, const char *text);
int lcdui_list_append_image(int list, const char *text, const char *path);
int lcdui_list_selected(int list);
int lcdui_set_gauge(int gauge, int value);
int lcdui_get_gauge(int gauge);
int lcdui_choice_append(int choice, const char *text);
int lcdui_choice_count(int choice);
int lcdui_choice_selected(int choice, int index);
int lcdui_choice_set_selected(int choice, int index, int selected);
int lcdui_size(int handle);
int lcdui_delete(int handle, int index);
int lcdui_insert_text(int form, int index, const char *label,
                      const char *text);
int lcdui_clear(int screen);

/* commands and events */
int lcdui_command(const char *label, int type, int priority);
int lcdui_add_command(int screen, int command);
int lcdui_item_command(int item, int command);
int lcdui_set_default_command(int item, int command);
int lcdui_wait_event(struct lcdui_event *event);
int lcdui_destroy(int handle);
int graphics_taskmngr(void);
int opentty_setproc(const char *key, ...);
```

This mirrors the Lua `graphics` package one to one: alerts with a type and
timeout, tickers, gauges, spacers, images, choice groups, button items with
their own `ITEM` commands, item state events, fonts, layouts, list/choice
accessors and `graphics.vibrate`. See [LCDUI.md](LCDUI.md) for the event
structure and `res/apps/src/lcdui-demo.c` for a working showcase.

The `-stdlib` layer also exposes the clock and the Java heap to guest C
(declared in `opentty.h`):

```c
long time(long *tloc);      /* seconds since epoch, UTC (SYS_TIME 13) */
void gc(void);              /* run the host garbage collector */
int mem_total(void);        /* Java heap: total KB (like `free`) */
int mem_free(void);         /* Java heap: free KB */
int mem_used(void);         /* Java heap: used KB (total - free) */
```

Minimal event loop:

```c
#include "../../lib/lcdui.h"

int main(void)
{
    struct lcdui_event event;
    int form = lcdui_new(LCDUI_FORM, "Native app", 0, 0);
    int close = lcdui_command("Close", LCDUI_COMMAND_EXIT, 1);

    opentty_setproc("name", "native-app");
    lcdui_append_text(form, "Status", "Ready");
    lcdui_add_command(form, close);
    lcdui_display(form);
    for (;;) {
        if (!lcdui_wait_event(&event)) continue;
        if (event.type == LCDUI_EVENT_COMMAND && event.command == close) {
            return 0;
        }
    }
}
```

When no event exists, `lcdui_wait_event` returns `0` and suspends the ELF
process. Do not exit then; call it again when resumed. `lcdui_display` registers
the screen with the task manager. A `LCDUI_COMMAND_SCREEN` command can call
`graphics_taskmngr()` to implement **Switch to...**. See [LCDUI.md](LCDUI.md)
and `res/apps/src/hello-lcdui.c` for all constants and event details.

## Dynamic libraries

OpenTTY supports a limited RISC-V dynamic loader for `ET_DYN` shared objects.
It handles `DT_NEEDED` dependencies and supported symbols/relocations eagerly.

```sh
./build-elf.sh res/apps/src/libutil.c -shared -o res/apps/dist/libutil.so
./build-elf.sh res/apps/src/dcalc.c -stdlib res/apps/dist/libutil.so \
  -o res/apps/dist/dcalc
```

The loader searches the program directory, `/lib/`, and `/bin/`. Package every
dependency. See `libutil.c`, `dcalc.c`, `libinit.c`, and `elflife.c` for working
imports, transitive dependencies, constructors, and destructors.

Use shared objects for reusable app code, not as a replacement for `-stdlib`.
An executable that calls `printf`, allocation, files, or LCDUI still needs
`-stdlib`.

Packaged libraries (install with `pkg install <name>`; headers live in
`res/lib/` for native builds):

| Package | Header | Provides | Depends on |
| --- | --- | --- | --- |
| `libstr` | `res/lib/libstr.h` | `str_trim`/`str_ltrim`/`str_rtrim`, `str_split`, `str_startswith`/`str_endswith`, `str_indexof`, `str_replace_char`, case conversion, `str_itoa`/`str_utoa`, `str_dup_range` | — |
| `libconf` | `res/lib/libconf.h` | INI-style `key=value` parser (`conf_parse`/`conf_load`/`conf_save`, `conf_get`/`conf_get_int`/`conf_set`/`conf_remove`) | `libstr` |
| `libhash` | `res/lib/libhash.h` | `hash_crc32`, `hash_adler32`, `hash_fnv1a`, `hash_md5`, `hash_sha1`, `hash_hex`/`hash_from_hex`, `hash_base64_encode`/`hash_base64_decode` | — |
| `liburl` | `res/lib/liburl.h` | `url_parse`, `url_build`, `url_port`/`url_default_port`, `url_encode`/`url_decode`/`url_decode_form`, `url_query_get` | `libstr` |
| `libutil` | — | Small integer helpers (`add`, `sub`, `mul`, `rotl`, …) | — |
| `libgeo` | — | Geometry helpers | — |
| `libinit` | — | Constructor/destructor and transitive-`DT_NEEDED` test library | `libutil` |

For example, an application using `libconf` links against the `.so` and
`-stdlib`, then loads the shared libraries at runtime from `/lib/`:

```sh
./build-elf.sh myapp.c -stdlib res/apps/dist/libconf.so \
    -o res/apps/dist/myapp
```

Shipped applications built on these libraries (`pkg install <app>` installs its
library dependencies automatically):

| App | Source | Uses | Examples |
| --- | --- | --- | --- |
| `strtool` | `res/apps/src/strtool.c` | `libstr` | `strtool trim "  hi  "`, `strtool split "a,b,c" ,`, `strtool upper --file /etc/hostname` |
| `cfgtool` | `res/apps/src/cfgtool.c` | `libconf`, `libstr` | `cfgtool set /etc/app.conf net port 4096`, `cfgtool get /etc/app.conf net port`, `cfgtool dump /etc/app.conf` |
| `digest` | `res/apps/src/digest.c` | `libhash`, `libstr` | `digest -s abc`, `digest b64enc /etc/hostname`, `digest b64dec -s YWJj` |
| `urltool` | `res/apps/src/urltool.c` | `liburl`, `libstr` | `urltool parse https://opentty.fun:8443/v1?q=a+b`, `urltool query <url> q`, `urltool encode "a b"` |

## Assembly and raw syscalls

Prefer `opentty.h` from C. RV32IM assembly passes arguments in `a0` through
`a6`, the syscall number in `a7`, and receives the result in `a0`:

```asm
    li  a0, 1          # stdout
    la  a1, message
    li  a2, 6
    li  a7, 4          # SYS_WRITE
    ecall
```

Syscall numbers follow the Linux RISC-V generic ABI (`a7` = number,
`a0`-`a5` = arguments, result in `a0`). Supported calls in `src/ELF.java`
(`handleSyscall`) are:
`17 getcwd`, `23 dup`, `24 dup3`, `25 fcntl`, `29 ioctl`, `34 mkdirat`,
`35 unlinkat`, `48 faccessat`, `49 chdir`, `56 openat`, `57 close`,
`59 pipe2`, `61 getdents64`, `62 lseek`, `63 read`, `64 write`, `65 readv`,
`66 writev`, `67 pread64`, `68 pwrite64`, `71 sendfile`, `78 readlinkat`,
`79 newfstatat`, `80 fstat`, `82 fsync`, `93 exit`, `94 exit_group`,
`98 futex`, `101 nanosleep`, `113 clock_gettime`, `115 clock_nanosleep`,
`124 sched_yield`, `129 kill`, `134 rt_sigaction`, `135 rt_sigprocmask`,
`140 setpriority`, `141 getpriority`, `157 setsid`, `160 uname`,
`161 sethostname`, `162 gethostname`, `165 getrusage`, `166 umask`,
`169 gettimeofday`, `172 getpid`,
`173 getppid`, `174 getuid`, `175 geteuid`, `176 getgid`, `177 getegid`,
`178 gettid`, `191 getrlimit`, `214 brk`, `215 munmap`, `216 mremap`,
`222 mmap`, `226 mprotect`, `261 prlimit64`, `278 getrandom`, `291 statx`,
`439 faccessat2`, the socket family `198 socket`, `200 bind`, `201 listen`,
`202 accept`, `203 connect`, `204 getsockname`, `205 getpeername`,
`206 sendto`, `207 recvfrom`, `208 setsockopt`, `209 getsockopt`,
`210 shutdown`, and private extensions `4000 setjmp`, `4001 longjmp`,
`4002 signal`, `4003 alarm`. `220 clone` and `260 wait4` are not
implemented (return `-ENOSYS`).

Behavior notes:
- `pipe2` (`59`) returns two real file descriptors into the guest fd table
  backed by an in-process FIFO: `write` appends, `read` drains, both block or
  return `0` when the guest pipe has no data, and `fstat` reports `S_IFIFO`.
  Pipe fds are closed by `close` like any other fd.
- `alarm` (`4003`) stores the requested seconds per-process and returns the
  previous value (time is not advanced; this is a placeholder for
  `signal(SIGALRM)`).
- `umask` (`166`) returns the old per-process umask and sets the new one
  (`mode & 0777`). `setpriority`/`getpriority` store the process priority.
- `setsid` (`157`) returns the process PID (the process is its own session
  leader), `getgid`/`getegid` return `0` (root group).
- `getrusage` (`165`) zero-fills the 144-byte `struct rusage` and returns `0`.
- `faccessat`/`faccessat2` (`48`/`439`) check the path against the VFS/RMS
  and `/mnt`, returning `0` or `-ENOENT`. `readlinkat` (`78`) always reports
  `-EINVAL` (no symlinks) for existing paths and `-ENOENT` otherwise.
- `gethostname` (`162`) returns the per-process host name, seeded from
  `/etc/hostname` (fallback `opentty`) on first use; `sethostname` (`161`,
  name length capped at 64 bytes) updates it **and** persists it to
  `/etc/hostname`, so both the Lua shell and ELF guests share one host name
  like a real system.

Examples: `hello.s`, `cat.s`, `netsock.s`,

`res/lib/opentty.h` also exposes the IPv4 socket API for C programs. Build the
included echo services with `-lib`:

```sh
./build-elf.sh res/apps/src/udp-echo.c -lib -o res/apps/dist/udp-echo
./build-elf.sh res/apps/src/tcp-echo.c -lib -o res/apps/dist/tcp-echo
```

`udp-echo` binds UDP port 18080, receives one datagram, and echoes it to the
sender. `tcp-echo` binds TCP port 18081, accepts one connection, and echoes one
received chunk. Both use `sockaddr_in_init()` so `sin_port` has network byte
order.

`-stdlib` uses private `ecall` IDs starting at `1000`. Never hard-code those
from an app; use the headers and runtime wrappers.

## On-device compiler

`c4cc` is a small native compiler packaged at `/bin/c4cc`. It writes an ELF32
little-endian `ET_EXEC` RV32IM file itself, so no host toolchain is needed on
the device:

```c
int main(void) {
    int n = 0;
    int *p = &n;
    while (n < 3) n = n + 1;
    if (*p == 3) printf("answer=%d\n", n);
    return 0;
}
```

Use `c4cc hello.c [hello]`. It produces a single-load-segment ELF32
little-endian `ET_EXEC` at `0x10000`, using direct RV32IM instructions and
OpenTTY `ecall`s; it never invokes a linker on-device.

The intentionally bounded subset is one `int main(...)` definition; local
`int`, `char`, and single-level pointer declarations (one declarator per
statement); integer, hexadecimal, string, and character literals; assignment;
`+ - * / %`, comparisons, `== !=`, `&& ||`, and unary `+ - ! & *`; blocks,
`if`/`else`, `while`, and `return`. Locals use fixed stack-frame slots. A
declared `char` loads and stores one byte; pointer dereference is a 32-bit
word access. There are no globals, arrays, structs, casts, `for`, functions,
or comma declarations.

`main` may declare up to two parameters, `int main(int argc, char **argv)`
(names `argc` and `argv` in either order): `argc` reads the argument count and
`argv` points to the argument pointer array. Pointer arithmetic is byte-based,
so the second argument is `*(argv + 4)`, not `argv[1]` (subscripting is not part
of the c4cc subset). `c4` supports the usual `argv[1]` syntax.

Quoted includes are supported as bounded textual source fragments:

```c
#include "common.inc"       // resolved next to the including source
#include "/home/common.inc" // direct VFS path
```

Includes are recursive (maximum depth 8) and the combined source is limited to
32 KiB. A small line-oriented preprocessor then runs over the spliced text:
`#define` (object-like), `#undef`, `#if`, `#ifdef`, `#ifndef`, `#elif`,
`#else`, `#endif`, and `#error` are supported, and macros expand at token
level inside `#if` expressions (`defined(M)` works) without ever expanding
inside strings or comments:

```c
#define GREETING "answer=%d\n"
#define SHOW 1
#if SHOW    // evaluates to 1
    printf(GREETING, 42);
#endif
```

Comments are replaced by a single space so parser line numbers stay accurate,
and skipped conditional bodies are emitted as blank lines. Function-like
macros and trailing `\` line continuations are rejected clearly. `#pragma` and
`#line` are ignored, and system headers such as `<stdio.h>` fail clearly
rather than pretending to provide host declarations. Keep include fragments
within the same subset.

Available calls are `puts`, `putchar`, `printf`, `malloc`, `free`, `memset`,
and raw OpenTTY file calls `open`, `read`, `write`, and `close`, with up to
seven integer/pointer arguments. `printf` accepts its normal format pointer
and arguments through the emulator formatter. The compiler accepts `//` and
`/* ... */` comments and common string escapes (`\n`, `\t`, `\\`, `\"`).

## Packaging

For the current `27.1` store:

1. Keep source in `res/apps/src/<name>.c`.
2. Build to `res/apps/dist/<name>`.
3. Copy the exact binary to `apps/<major>/dev/<name>`.
4. Add an entry to both `apps/<major>/sources.lua` and `src/etc/sources`.
5. Set `riscv = true` and list shared-library dependencies.

```lua
["hello"] = {
    remote = "dev/hello",
    here = "/bin/hello",
    riscv = true,
    description = "Example RISC-V C application"
},
```

The two catalog files must stay byte-identical. For a new major release, copy
the previous `apps/<major>/` tree first.

## Testing and troubleshooting

Start from these working examples:

| Source | Covers |
| --- | --- |
| `hello.c` | Arguments, output, basic library calls. |
| `libc-demo.c` | Strings, memory, heap, formatting, and 32/64-bit arithmetic. |
| `brainfuck.c` | File reads, dynamic buffers, and cleanup. |
| `hello-lcdui.c` | Fields, commands, events, alerts, and task manager integration. |
| `dcalc.c` | Shared-library imports. |

```sh
./build-elf.sh res/apps/src/hello.c -stdlib -o /tmp/hello
file /tmp/hello
riscv64-unknown-elf-readelf -h -l /tmp/hello
```

If loading fails, confirm ELF32 little-endian, `ET_EXEC`, `EM_RISCV`, RV32IM
(or RV32IMFD for `-fp` binaries), and an entry below `0x100000`. If an app
crashes, check every allocation and I/O result, remove unsupported host-library
dependencies, reduce memory use, rebuild float apps with `-fp`, and add `printf`
checkpoints. `src/ELF.java` is the final
reference for loader, heap, syscall, process, and LCDUI behavior.
