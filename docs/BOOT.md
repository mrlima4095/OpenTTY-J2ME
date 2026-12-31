# OpenTTY Boot Menu

OpenTTY reads a GRUB-style boot configuration from `/boot/grub.cfg`
(RMS-backed). This document explains the entries
it accepts, the boot flow, and how path-based chroots work. For a step-by-step
tutorial on booting from a JSR-75 card, see [Using JSR-75 (`/mnt`)](JSR75.md).

## Configuration File

`/boot/grub.cfg` lives in the RMS-backed `/boot/` tree and is read with
`read("/boot/grub.cfg", globals)` (which also expands `$VAR` from `scope.ENV`).
On a fresh install it does not exist yet: `Setup()` opens the **Config. OpenTTY**
wizard with a default `OpenTTY` entry (`root=/`, `init=/bin/init`). You can also
write the file directly as root with `io.write(content, "/boot/grub.cfg")`.

The format is a small, GRUB-inspired language:

```
set default=0

menuentry "OpenTTY" {
    root=/
    init=/bin/init
}
```

### Global settings

| Setting   | Meaning                                                        |
|-----------|----------------------------------------------------------------|
| `timeout` | Accepted for GRUB compatibility but **ignored** — no countdown. |
| `default` | Accepted for GRUB compatibility but **ignored** — no preselect or auto-boot. |

### Menu entries

A `menuentry "Title" { ... }` block declares one boot candidate:

| Setting | Default     | Meaning                                                            |
|---------|-------------|--------------------------------------------------------------------|
| `root`  | `/`          | Root of the booted system. `/` boots the normal OpenTTY (RMS). Any other absolute path (typically `/mnt/<root>/`) is used as a chroot root. |
| `init`  | `/bin/init`  | Script executed as PID 1 relative to `root`.                       |

Comments start with `#` and blank lines are ignored.

## Boot Flow

1. `Boot()` first runs `Setup()` (boot config, credentials, device name,
   mirror) so a fresh install completes its wizard before booting.
2. `Boot()` reads `/boot/grub.cfg` and counts `menuentry` blocks
   (`countbootEntries`):
   - **Zero** (empty/missing config) → boots `/` with `/bin/init` directly.
   - **One** → parsed with `parseBootEntry` and booted directly with
     `BootEntry(entry)` (no menu is shown).
   - **Two or more** → a `List` titled "Boot Menu" waits for the user to pick
     an entry and press **Boot** (or tap a line). There is no countdown.
3. `BootEntry()` passes `root` and `init` to `Boot(root, init)`, which:
   - sets `chroot` to `root` (`""` for `/`) and seeds `globals` with
     `ROOT = root`, `PWD = "/home/"`, `USER = "root"`, `ALIAS = {}`;
   - reads and executes `init` as PID 1 with `arg[0] = init`, using `globals`
     as its scope (so `/bin/init` seeds `globals["ENV"]`, the base
     environment cloned into every child scope).
4. **Manual Boot** on the menu lets you type `Root` and `Init` for a one-off
   boot without editing `/boot/grub.cfg`.

## Chroot (`root=/mnt/...`)

When `root` is not `/`, it must be an absolute path to a folder on the real
file system (a JSR-75 `FileConnection` root, typically on an SD card). That
folder becomes the system root: paths used by `init`, the shell, apps, and the
ELF emulator are redirected inside it.

- `solvepath(path, scope)` prepends `scope["ROOT"]` to absolute paths.
- `redirect(path)` prepends the boot `chroot` to paths not already under it.

Both are applied in `getInputStream`, `write`, `deleteFile`, and from Lua in
`dirs`, `chdir`, `MKDIR`. Global mounts are excluded: `/boot`, `/proc`, `/tmp`,
`/mnt`, `/dev` are never redirected, and neither is a path already inside the
chroot root.

Example — a second boot candidate running from an SD card:

```
menuentry "OpenTTY" {
    root=/
    init=/bin/init
}

menuentry "OpenTTY SD (chroot)" {
    root=/mnt/Card/OpenTTY/
    init=/bin/init
}
```

See [Using JSR-75 (`/mnt`)](JSR75.md) for the full tutorial: permissions,
building the root tree, and booting directly into `/mnt`.

## Where the code lives

`src/OpenTTY.java`: `SetupBoot`, `Boot`, `BootEntry`, `countbootEntries`,
`parseBootEntry`, `redirect`, `solvepath`. Menu entries are plain
`Hashtable`s with `title`, `root`, `init` keys (no `BootEntry` class).
Lua-side redirection hooks for `dirs`/`chdir`/`MKDIR` are in `src/Lua.java`.
