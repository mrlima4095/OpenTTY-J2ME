OpenTTY Java Edition
Copyright (C) 2026 - Mr. Lima

---

[ General ]

- Boot menu `root=` chroots translate `io.mount`, `os.mkdir` and `chdir` paths with ROOT, so `ls`, `touch` and `pkg` work as in runtime `chroot`
- New top-level VFS directories (e.g. `mkdir /var`, `/usr`) can be created on the real root without being added by default; `touch /var/www/index.html` creates missing parent folders and persists them in `/etc/vfs.conf`
- `rm` removes new top-level VFS directories with their contents and cleans up `/etc/vfs.conf`; `/bin`, `/etc`, `/lib`, `/root` and `/boot` stay protected
- WebProxy `/cli/password` lets account holders change their password from the panel

[ Lua ]

- Added support to change max characters in TextBox screens and change the content type, same as TextFields

[ ELF ]
