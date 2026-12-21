OpenTTY Java Edition
Copyright (C) 2026 - Mr. Lima

---

[ Shell ]

- `pkg install` now installs packages sequentially, one at a time, on the same interpreter; removed the multi-select package list UI and the background-thread/yield install path that could freeze the device.
- `pkg list riscv` displays available packages to install that requires ELF emulator on environment

[ Lua ]

- Font handling is fault-tolerant on devices that lack a requested font combination: font parsing/application falls back safely (face/style/size/default) instead of crashing canvas or `StringItem` rendering.
- Exiting a Lua process now returns to the launching process screen (for example, Explorer -> Nano) instead of an arbitrary active process screen.
- Nano/Explorer fixes remain active: Nano respects the current path for relative files and supports opening files with a save prompt/file picker; Explorer marks directories with `/`, opens text files in Nano, keeps the editor on screen after Open, and supports rename/copy/move/multi-select delete.

[ ELF ]

- Emulator syscall ABI migrated from ARM EABI to Linux RISC-V asm-generic (`unistd`) numbering (`ecall`, `a7` syscall number, `a0-a5` arguments, `a0` return), including `openat`-based file open/path handling.
- `clone/fork` and `wait4` implemented (basic fork by copying guest/process state; child returns `0`, parent returns child PID; `wait4` reports exited/running child status).
- RISC-V libc/lib32 wrappers, raw assembly demos, and busybox raw syscall wrappers updated to the new Linux RISC-V syscall numbers and rebuilt.
- Added `getuid()` to the RISC-V libc wrapper, returning the emulator process uid used by VFS permission checks.
- Added `opentty_copy(src, dest)`, the ELF equivalent of Lua's path-to-path `io.copy`, returning `0` on success and `127` when the source does not exist.
- Added `opentty_getprop(key, buffer, size)`: keys without a leading `/` read MIDlet/JAD properties, while keys such as `/microedition.platform` read Java system properties.
- `wait4` is thread-aware: on the UI thread it reaps already-exited children and returns `ECHILD` immediately for a live child, so the screen is never held; background jobs block until the child is reaped. The wait loop reaps before checking for live children, so a child exiting between polls is not missed.
- ELFs that fail to load (for example, a missing shared library) no longer stay registered as running processes.
- The instruction limit now ends the process with a timeout status and prints a message instead of stopping silently. A wall-clock limit stops foreground ELFs after 5 seconds and background ELFs after 30 seconds, so a guest infinite loop cannot freeze the UI indefinitely.