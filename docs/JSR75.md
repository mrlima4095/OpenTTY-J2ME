# Running OpenTTY from JSR-75 (`/mnt`) — Tutorial

OpenTTY normally stores its system tree (`/bin`, `/etc`, `/lib`, `/boot`, `/home`)
in **RMS RecordStores**, with bundled resources as a seed. On devices that
support **JSR-75** (`javax.microedition.io.file`, the FileConnection API), the
real device filesystem is mounted at **`/mnt/`**. You can put a complete system
tree there and boot straight into it as a chroot, so RMS is no longer the main
storage backend.

This guide covers what you need, how `/mnt` and chroot work, how to build a root
on the card, and how to configure `/boot/grub.cfg` so OpenTTY boots directly
into `/mnt/...`.

## 1. RMS vs JSR-75

| Area | Backend | Persistence | Notes |
|------|---------|-------------|-------|
| `/bin/`, `/etc/`, `/lib/`, `/boot/`, `/home/`, `/root/` | RMS RecordStores (plus jar resource seeds) | Device RMS | Default root (`root=/`). `/boot/grub.cfg` always lives here. |
| `/mnt/` | JSR-75 `FileConnection` | Real filesystem / SD card | Shared by **every** boot entry; never redirected by chroot. |
| `/tmp/`, `/proc/`, `/dev/` | In-memory / virtual | Volatile | Shared global mounts. |

`FileConnection` paths are formed by stripping `/mnt/` and opening
`file:///<path>` (`Connector.READ` for reads, `Connector.READ_WRITE` for writes
and `mkdir`). JSR-75 listing of `/mnt/` uses
`FileSystemRegistry.listRoots()` — typically entries like `C:/`, `E:/`,
`SDCard/`.

## 2. Requirements

1. **JSR-75 support** on the device (MIDP-2.0 + `javax.microedition.io.file`).
   Test by running `ls /mnt/` in the OpenTTY shell: you should see the device's
   storage roots (e.g. `C:/`). An empty list means JSR-75 is missing or denied.
2. **FileConnection permissions**: `javax.microedition.io.Connector.file.read`
   and `javax.microedition.io.Connector.file.write`. The shipped JAD only
   declares socket permissions, so on strict devices you must grant these at
   install/runtime prompts or add them to `MIDlet-Permissions` when building
   your own JAD. A `SecurityException` is reported as error `13`.
3. **A writable directory** on the real filesystem with enough space for the
   system tree (a few MB for the Lua apps, more for ELF binaries).
4. **First-run setup already completed** (username/password, device name,
   mirror). `Boot()` runs `Setup()` *before* reading `/boot/grub.cfg`, so a
   fresh install always shows the setup wizard first.

## 3. How chroot works

There are two related path mechanisms:

- **Boot-level chroot** (`OpenTTY.chroot`): set from `root=` in
  `/boot/grub.cfg`. The chosen root is also written to `globals["ROOT"]` and
  inherited by every child scope. `OpenTTY.redirect(path)` rewrites paths that
  are not already under the chroot root, e.g.
  `/etc/fstab` → `/mnt/Card/OpenTTY/etc/fstab`.
- **Per-scope `ROOT`**: `solvepath(path, scope)` prepends `scope["ROOT"]` to
  absolute paths before `redirect()` runs. Containers (see `docker`) use this
  to point a single process at `/mnt/docker/<id>/` without changing the boot
  root.

`redirect()` and `solvepath()` are applied in `getInputStream`, `write`,
`deleteFile`, and from Lua in `io.dirs`, `os.chdir`, and `os.mkdir`.

**Global mounts are never redirected:** `/boot`, `/proc`, `/tmp`, `/mnt`,
`/dev`, plus any path already inside the chroot root. Consequences:

- `/boot/grub.cfg` stays in RMS even when you boot from `/mnt/...`, so you can
  always get back to the default entry.
- `/mnt/` always shows the real filesystem; it is not nested inside the chroot.
- `/tmp` is RAM, `/proc` and `/dev` are virtual — they are shared with the
  booted system.

**Important:** when `root=/mnt/Card/OpenTTY/`, `/bin/init` resolves to
`/mnt/Card/OpenTTY/bin/init` and is read **only** through `FileConnection`.
The JAR's built-in `/bin/*` resources are *not* used for redirected paths, so
the chroot directory must contain its own `init` and apps. `init=` is launched
as PID 1 with `arg[0]` set to the init program. `/bin/init` is the standard
script: it seeds `globals["ENV"]` (the base environment inherited and cloned
by every child scope via `cloneScope`), mounts `io.read("/etc/fstab")`, and
opens `/bin/xterm`.

## 4. Prepare a rootfs on `/mnt`

Replace `Card/` below with the storage root name reported by `ls /mnt/` on your
device (e.g. `C:/`, `E:/`, `SDCard/`). From the normal OpenTTY boot (`root=/`),
run as root (`su` if needed):

```lua
-- Create the tree (os.mkdir adds the trailing slash required by JSR-75).
local root = "/mnt/Card/OpenTTY/"
for _, dir in ipairs({ "bin/", "etc/", "lib/", "home/", "boot/", "tmp/", "dev/", "proc/", "mnt/" }) do
    os.mkdir(root .. dir)
end

-- Copy the essential seed files from RMS/JAR resources to the card.
local files = {
    "/bin/init", "/bin/xterm", "/bin/sh", "/bin/lua",
    "/etc/fstab", "/etc/motd", "/etc/os-release", "/etc/sources",
    "/lib/libcore.so", "/lib/math.lua"
}
for i = 1, #files do
    local dest = root .. string.sub(files[i], 2)
    local status = io.copy(files[i], dest)
    print(files[i] .. " -> " .. status)
end
```

`io.copy(source, target)` reads the source with `getInputStream()` (RMS or JAR
resource) and writes the target with `midlet.write()` (FileConnection), so it
works across backends. Status `0` means success. To copy all bundled apps and
configs automatically, iterate `io.dirs("/bin/")` and `io.dirs("/etc/")` and
copy each entry (skip `..`). Keep `/etc/fstab` inside the chroot: `/bin/init`
mounts it through `io.mount()`, which registers the `ls` listings for the
redirected directories.

Check the result with `io.dirs("/mnt/Card/OpenTTY/bin/")` or
`cd /mnt/Card/OpenTTY/ ; ls`.

## 5. Configure the boot menu

`/boot/grub.cfg` is a small GRUB-style file stored in the RMS-backed `/boot/`
tree and read with `read()` (which expands `$VAR` from `scope.ENV`). Each entry
takes `title`, `root`, and `init`
(defaults: `OpenTTY`, `/`, `/bin/init`). `set default=N` and `set timeout=N`
are accepted but **ignored** — there is no preselect and no auto-boot.

- **Exactly one `menuentry`** → boots directly, no menu shown.
- **Two or more entries** → a `List` menu appears; pick an entry and press
  **Boot** (or tap the line).

### Boot directly into `/mnt` (single entry)

Write `/boot/grub.cfg` as root from the shell:

```lua
io.write('menuentry "OpenTTY SD" {\n    root=/mnt/Card/OpenTTY/\n    init=/bin/init\n}\n', "/boot/grub.cfg")
```

Or use the setup wizard: **Config. OpenTTY → New** with
`Title = OpenTTY SD`, `Root = /mnt/Card/OpenTTY/`, `Init = /bin/init`, then
remove the default `OpenTTY` entry so only one entry remains.

### Dual boot (RMS default + SD chroot)

```
set default=0

menuentry "OpenTTY" {
    root=/
    init=/bin/init
}

menuentry "OpenTTY SD (JSR-75)" {
    root=/mnt/Card/OpenTTY/
    init=/bin/init
}
```

### One-off boot

From the boot menu choose **Manual Boot** and enter
`Root = /mnt/Card/OpenTTY/`, `Init = /bin/init`.

### Desktop shim

`bash pc/run.sh root=/path/to/rootfs` copies that directory into
`data/mnt/<name>` and boots `root=/mnt/<name>` — useful for testing a chroot
tree before copying it to a phone. The shim's `FileSystemRegistry.listRoots()`
caches `data/mnt/` subdirectories at startup, so restart `run.sh` after adding
a new storage root.

## 6. Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `ls /mnt/` is empty | JSR-75 unavailable, or `file.read` permission denied. Grant permissions / check device support. |
| `Boot Error: init not found: /bin/init` | The chroot tree is missing `/bin/init`, or `root=` points to the wrong JSR-75 root (check trailing `/` and case sensitivity). |
| Error `13` on write/mkdir | `SecurityException` — grant `Connector.file.write`, or the path is outside allowed storage. |
| Error `127` / `1` on read | File does not exist on the card (paths may be case-sensitive on some filesystems). |
| Edited `/boot/grub.cfg` has no effect | `/boot/` is root-writable only, and the file must be saved under `/boot/grub.cfg` (RMS), not inside the chroot. |
| Apps installed under `/bin` do not appear after chroot | They are in RMS outside the chroot; copy them into `/mnt/Card/OpenTTY/bin/`. |
| `ls` shows an empty `/bin/` or `/etc/` inside the chroot | `io.mount()` uses the chroot's `/etc/fstab`; copy it and list the files you put on the card. |
| Want to go back to RMS | Add the `root=/` entry back to `/boot/grub.cfg` and select it (or leave only that single entry). |

## Code references

- `src/OpenTTY.java`: `Boot`, `BootEntry`, `parseBootEntry`, `redirect`,
  `solvepath`, `getInputStream`, `write`, `deleteFile`
- `src/Lua.java`: `dirs`, `chdir`, `MKDIR`, `COPY`, `GETENV`/`SETENV` (`scope.ENV`)
- `docs/BOOT.md`: boot configuration reference
- `docs/FILESYS.md`: filesystem layout reference
