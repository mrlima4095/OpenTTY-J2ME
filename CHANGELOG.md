OpenTTY Java Edition
Copyright (C) 2026 - Mr. Lima

---

Release 1.19.1 (build 2026-1.19.1-04x82)

[ Shell ]

- `pkg install` now installs packages sequentially, one at a time, on the same interpreter; removed the multi-select package list UI and the background-thread/yield install path that could freeze the device.
- `pkg list riscv` displays available packages to install that requires ELF emulator on environment

[ Lua ]

- Font handling is fault-tolerant on devices that lack a requested font combination: font parsing/application falls back safely (face/style/size/default) instead of crashing canvas or `StringItem` rendering.
- Exiting a Lua process now returns to the launching process screen (for example, Explorer -> Nano) instead of an arbitrary active process screen.
- Nano/Explorer fixes remain active: Nano respects the current path for relative files and supports opening files with a save prompt/file picker; Explorer marks directories with `/`, opens text files in Nano, keeps the editor on screen after Open, and supports rename/copy/move/multi-select delete.

[ ELF ]

- Emulator syscall ABI migrated from ARM EABI to Linux RISC-V asm-generic (`unistd`) numbering (`ecall`, `a7` syscall number, `a0-a5` arguments, `a0` return), including `openat`-based file open/path handling.
- `clone/fork` and `wait4` are not implemented: they report `-38` (`ENOSYS`) instead of copying guest/process state or blocking the UI thread. Use `opentty_spawn` and `opentty_waitpid` for child processes.
- RISC-V libc/lib32 wrappers, raw assembly demos, and busybox raw syscall wrappers updated to the new Linux RISC-V syscall numbers and rebuilt.
- Added `getuid()` to the RISC-V libc wrapper, returning the emulator process uid used by VFS permission checks.
- Added `opentty_copy(src, dest)`, the ELF equivalent of Lua's path-to-path `io.copy`, returning `0` on success and `127` when the source does not exist.
- Added `opentty_getprop(key, buffer, size)`: keys without a leading `/` read MIDlet/JAD properties, while keys such as `/microedition.platform` read Java system properties.
- ELFs that fail to load (for example, a missing shared library) no longer stay registered as running processes.
- The instruction limit now ends the process with a timeout status and prints a message instead of stopping silently.
- Default guest RAM is 512 KB and `gp` is initialised from `__global_pointer$`, so gp-relative globals work out of the box; increase it with `memelf <kb>` when running larger programs such as `c4`, `c4cc` or `hello-lcdui`.
- Fixed canonical PLT self-loops (`SHN_UNDEF` dynsymbols with a nonzero `st_value`), added deferred relocations and sibling shared-library discovery, and rebuilt `libinit.so` with `DT_NEEDED [libutil.so]`. Constructors/destructors now finish before process cleanup, so `elflife` terminates cleanly in both foreground and background (including on `kill`).
- `c4cc` emits the current RISC-V syscall ABI in generated ELFs (`exit=93`, `read=63`, `write=64`, `close=57`, `open` via `openat` with `AT_FDCWD`) and accepts `int main(int argc, char **argv)` as well as `int main(void)`; `c4` accepts standard `argv[1]`. See `docs/ELF/README.md` for the c4cc argument-access subset.
- `hello-lcdui` was rebuilt for the RISC-V ABI; its Close command exits through a clean RISC-V `exit` syscall.
- ELF processes are named after their executable basename by default, and catalog ELF apps call `opentty_setproc("name", ...)`, so `ps` and the task manager display `c4cc`, `c4`, `elflife`, `hello-lcdui`, etc. instead of a generic `elf` label.
- `res/lib/opentty.h` socket wrappers now use the Linux RISC-V syscall numbers (`198`-`209`); rebuilt `nc2`, `nc-c`, `udp-echo` and `tcp-echo`, and wired `sethostname`/`gethostname` into syscall dispatch.
- `uname` now mirrors the Lua `/bin/uname` values: `J2ME` as sysname, the host name from `/etc/hostname`, `VERSION` as release, the build string as version, `PROFILE` as machine, and `CONFIG` as domain name; the bounds check now covers all six 65-byte fields.

[ Tests ]

- `tests/run_all.sh` passes all six suites: Lua syntax, appstore DB (`check_sources.py`), ELF headers (`check_elves.py`), JVM ELF emulator (including the C socket echo apps), Lua runtime, and rock payloads.
- Headless desktop-shim smoke checks `elflife` foreground/background, `dcalc`, `c4`, `c4cc` with `argc`/`argv`, and process names for the 14 catalog ELF apps.
