# OpenTTY File System

OpenTTY's **virtual file system** provides a unified, hierarchical interface over
several storage backends: **RMS RecordStores** (`/home/`, `/bin/`, `/etc/`,
`/lib/`), the **device file system** (`/mnt/`, JSR-75), **virtual files**
(`/proc/`, `/dev/`), and **in-memory storage** (`/tmp/`).

## Layout

```
/
├── /home/   # RMS RecordStores — user files (persistent)
├── /root/   # Protected home of the root user (RMS)
├── /boot/   # Kernel & boot strapping files (RMS, root-writable)
├── /tmp/    # Temporary in-memory storage (volatile)
├── /mnt/    # Real device file system (JSR-75)
├── /bin/    # Executables & scripts (packaged in RMS)
├── /etc/    # Configuration files (RMS)
├── /lib/    # Lua libraries & modules (RMS)
├── /dev/    # Virtual devices
└── /proc/   # Virtual process / system-info files
```

## Directory Details

### `/home/` — User storage

- **Backend**: plain RMS RecordStores directly under `/home/`; everything
  inside a folder (`/home/<dir>/...`) uses the paged VFS stores
- **Permissions**: read/write for the current user
- Persistent across sessions; user-specific data.
- A record store name cannot contain `/`, so a direct child of `/home/` is one
  record store named after the entry. A file keeps its data in record 1; an
  empty store is a folder marker (`mkdir` creates one). Files and nested
  folders inside a folder go through the same paged stores as `/bin` and
  survive restarts (the marker store plus `/etc/vfs.conf`).
- Removing a folder clears its pages, drops the nested mounts and deletes the
  marker store, so `rm /home/<dir>` removes the whole tree.

### `/root/` — Root home

- **Backend**: RMS (OpenRMS index 6)
- **Permissions**: root-only (UID 0). Regular users cannot read, write, or enter it.

### `/boot/` — Boot unit

- **Backend**: RMS (OpenRMS page 7 — next free page after `/root/`)
- **Permissions**: readable by all users; writable only by root (UID 0)
- Holds the kernel image (`vmlinuz`), ramdisk (`initrd.img`), boot config
  (`config`, `grub.cfg`). Seeded as jar resources, overridable via RMS.

### `/tmp/` — Temporary storage

- **Backend**: in-memory table
- **Permissions**: read/write for all users
- Volatile — lost when the MIDlet exits.

### `/mnt/` — Device file system

- **Backend**: JSR-75 `FileConnection` API
- **Permissions**: device-dependent
- Access to the real device's files and directories.
- See [Using JSR-75 (`/mnt`)](JSR75.md) for permissions, examples, and booting
  OpenTTY directly from a `/mnt/` chroot.

### `/bin/`, `/etc/`, `/lib/` — System directories

- **Backend**: packaged scripts stored in RMS
- **Permissions**: read-only for regular users; writable by root
- VFS **subdirectories** (e.g. `/bin/tools/`) are supported at any depth; each
  maps to its own page of the `OpenRMS` store via a stable path hash, and they
  persist across restarts into `/etc/vfs.conf`.

### `/dev/` — Virtual devices

- `stdin` — command input
- `stdout` — output display
- `null` — null device
- `random` — random bytes
- `zero` — zero bytes
- `tty` — terminal source

### `/proc/` — Virtual process files

- `cpuinfo`, `meminfo`, `uptime`, `version`
- per-process dirs `/proc/<pid>/` containing `cmdline`, `comm`, `stat`, `status`
- Regular users only see their own processes; root sees all.

## File Operations

```bash
ls /home/                 # List user files
ls /mnt/                  # List device roots

cat /home/notes.txt       # Read an RMS file
cat /tmp/buffer           # Read a temporary file

echo "hi" > /home/f.txt   # Write to a file
touch /tmp/tempfile       # Create a temporary file

mkdir /home/projects      # Create a directory
rm /home/oldfile.txt      # Delete a file
rm -r /bin/tools          # Remove a VFS subdirectory (root)
```

## Permissions Model

| Area | Regular user | Root (UID 0) |
|------|--------------|--------------|
| `/home/` | own files read/write | all |
| `/tmp/` | read/write | all |
| `/mnt/` | device-dependent | device-dependent |
| `/bin/`, `/etc/`, `/lib/` | read-only | read/write (+subdirs) |
| `/boot/` | read-only | read/write |
| `/root/` | denied | read/write |
| `/proc/` | own processes only | all |

## Special Features

- **VFS subdirectories**: `/bin|etc|lib|boot/...` folders persist into `/etc/vfs.conf`;
  `/home/<dir>/` uses the same paged stores (only `/home/` itself holds plain
  record stores)
- **Mount system**: create virtual directories via configuration
- **Path resolution**: automatic path completion
- **Storage management**: multiple physical files in a single RecordStore; memory
  managed through garbage collection

## Usage Examples

```bash
pwd                    # Show current directory
cd /home/              # Change to home directory
ls -a                  # List all files (including hidden)

cp /home/source.txt /tmp/copy.txt   # Copy files
rmsfix swap /bin/ /home/backup/     # Backup system files
```

## Limitations

- J2ME device capabilities constrain the filesystem
- RMS storage size limits apply
- Large files are limited by available memory
- Device security may restrict some operations

> `io.dirs(path)` returns entries only for `/tmp/`, `/mnt/<sub>`, the paged VFS
> subdirectories (`/bin|etc|lib|boot|home/<dir>/`), and exactly `/bin/`,
> `/etc/`, `/lib/`, `/boot/`, `/home/`. Any other path yields an empty table.
