# OpenTTY 27.1 test suite

Pre-release tests for OpenTTY. They run on a plain Linux box with only
`python3`, `lua`, `javac`/`java` and (fallback) the LLVM toolchain — no J2ME
device needed. The JDK 8 release build (`build.sh`) is covered by an optional
stage.

## Quick start

    ./tests/run_all.sh              # default 6 suites
    ./tests/run_all.sh --build      # + the JDK 8 release build

## Suites

| Suite | Command | Guards |
|---|---|---|
| Lua syntax | `tests/check_syntax.sh` | every `.lua` and every `#!/bin/lua` script in `src/`, `apps/`, `res/` parses (the maintainers' `assert(loadfile(...))` convention). |
| Appstore DB | `tests/check_sources.py` | each `apps/<major>/sources.lua`: `remote` files exist, `depends` resolve, `riscv=true` apps ship a real ELF, and `src/etc/sources` matches the newest catalog (`apps/<major>/sources.lua`). |
| ELF headers | `tests/check_elves.py` | every shipped RISC-V binary is ELF32 LE, `EM_RISCV` (243), `ET_EXEC`/`ET_DYN`, and `ET_EXEC` entry < 1 MB (the emulator's guest RAM). |
| Lua runtime | `tests/lua/run_lua.sh` | boots the desktop shim headless and checks `src/Lua.java` semantics: numeric/generic `for` keep iterating when the body's last statement returns a value, `break`/`return` inside loops, `and`/`or` short-circuit, `tonumber("")` is nil, `t[#t] = nil` shrinks, multi-assignment takes the first value, and an anonymous function in a table constructor keeps its whole body (nested `local function` + one-line `if ... end`). |
| ELF emulator | `tests/java/run_java.sh` | runs the **real** `src/ELF.java` on the JVM against small J2ME stubs and executes the shipped `res/apps/dist` binaries (`rev`, `tac`, `seq`, `factor`, `cal`, `rot13`, `memtest`) checking exact stdout. |
| Release build | `tests/build/run_j2me_build.sh` | runs `./build.sh --local` (JDK 8 + `sdkcli.jar` API stubs + ProGuard `-microedition`); verifies `MIDlet-Version: 27.1`, the full `ELF.class` emulator, and the `/boot`, `/bin`, `/lib`, `/etc/sources` seeds. |

## How the emulator test works

`src/ELF.java` is compiled verbatim alongside the tiny J2ME stubs in
`tests/java/stubs/` (`Lua`, `OpenTTY`, `Process` + the `javax.microedition.*`
interfaces it imports) and the harness in `tests/java/src/`. No emulator code
is modified or stubbed, so the tests exercise the exact code that ships on a
device.

The `memtest` fixture is rebuilt from `tests/java/memtest.c` +
`res/lib/libc.s` by `tests/java/build_rv.sh` using `clang`/`llvm-mc`/`ld.lld`
(the same pipeline `build-elf.sh -stdlib` uses) whenever an LLVM toolchain is
available; the test skips gracefully otherwise.

## Requirements

- `lua` 5.x (`check_syntax.sh`)
- `python3` (`check_sources.py`, `check_elves.py`)
- `javac`+`java` (`run_java.sh`, `run_lua.sh`, `run_j2me_build.sh`; JDK 8 and ProGuard for the release build)
- `clang`/`llvm-mc`/`ld.lld` (optional; only to rebuild the `memtest` fixture)