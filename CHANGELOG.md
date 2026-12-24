OpenTTY Java Edition
Copyright (C) 2026 - Mr. Lima

---

[ General ]

- First-boot setup now asks for a device name before the boot menu, and reuses the hostname field when navigating back.
- Lite builds omit `LuaCanvas` / `graphics.canvas`; normal builds deploy to the public mirror.

[ Shell ]

- `pkg list canvas` displays available packages to install that requires LuaCanvas on environment

[ ELF ]

- Guest C ABI (`res/lib/opentty.h`, `res/lib/libc.s`, `src/ELF.java`) now mirrors Lua's `audio` (`load`, `play`, `pause`, `volume`, `duration`, `time`), `push` (`register`, `unregister`, `list`, `pending`, `setAlarm`), `http` (`get`, `post`, generic `open`), `io.setstdout` (`opentty_setstdout`), and `java.*` / `java.midlet.*` (`class`, `name`, `thread`, `username`, `build`, `lite`, `uptime`).
- Added `opentty_connect`, `opentty_server`, `opentty_accept`, `opentty_peer` and `opentty_device` for real GCF TCP connections, and unified POSIX `connect()` with the same descriptor registration path.
- Added `opentty_setenv` / `opentty_expand_env` / `opentty_request` for environment and Lua service request access from ELF guests.
- Added `opentty_su(user, password)` as the ELF equivalent of `os.su` (switches UID/scope/proc identity; returns 0 on success, 13 on bad credentials).

[ Explorer ]

- Opening a file from `apps/1.19.2/file/explorer.lua` launches it in `nano` (via `io.popen`).
- Added `Run file as program` to execute the selected file with `io.popen`; on error it shows a form with the exit code/output and `Back` / `Switch to...` actions.
