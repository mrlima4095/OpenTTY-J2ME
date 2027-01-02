OpenTTY Java Edition
Copyright (C) 2027 - Mr. Lima

---

LTS Edition
End of support scheduled for July 2028

[ General ]

- Environment variables now live in `scope.ENV` instead of the global `midlet.attributes`; every child scope clones its own `ENV`, so containers and chrooted processes inherit derived envs without leaking back to the host
- New top-level VFS directories (e.g. `mkdir /var`, `/usr`) can be created on the real root without being added by default; `touch /[folder]/[folder]/[file]` creates missing parent folders and persists them in `/etc/vfs.conf`
- `rm` removes new top-level VFS directories with their contents and cleans up `/etc/vfs.conf`; `/bin`, `/etc`, `/lib`, `/root` and `/boot` stay protected
- Setup boot config lists all `/boot/grub.cfg` entries so you can create several, pick any of them to boot/mount (`root=` + `init=`), or edit the file manually before creating credentials
- Setup follows Boot Config -> Create Credentials -> Device Name -> Mirrors Config, skipping steps that are already configured so later steps are never missed
- Setup boot list always includes the default `menuentry "OpenTTY" { root=/ init=/bin/init }` (no version baked into `/boot/grub.cfg`), and Back on Credentials returns to the boot config without saving

[ Lua ]

- Added support to change max characters in TextBox screens and change the content type, same as TextFields
- Added function `graphics.switch(uid)` to change current screen to the specified process screen

[ ELF ]

- Added RV32F/D floating-point emulation (`float`/`double`, arithmetic, `fsqrt`, FMA, conversions, comparisons, `fclass`, `flw`/`fsw`/`fld`/`fsd`) using Java `Float`/`Double`; build float apps with `./build-elf.sh app.c -fp -stdlib` (`-march=rv32imfd`, ABI stays `ilp32`)
- `printf`/`sprintf`/`snprintf` now format `%f`, `%e`, and `%g` with real double values (default precision 6, `nan`/`inf`, `-0.0`)
- Guest `libc.s` library wrappers dispatch through `t0`/`t1` to preserve `a7` for 8-argument varargs; existing RV32IM binaries and the old `li a7,#LIB_*` wrapper convention remain fully supported
