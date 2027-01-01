#!/bin/bash
# build.sh - compile the busybox multi-tool for the OpenTTY RISC-V RV32IM ELF emulator.
#
# Usage: ./res/apps/busybox/build.sh
#   -> res/apps/busybox/busybox         (single ELF)
#   -> res/apps/busybox/applets/<name>  (copies of the same ELF, one per command)
#
# On the device, install applets/<cmd> as /bin/<cmd> (the shell resolves
# /bin/<name>, and busybox dispatches by basename(argv[0])).
#
# Requirements: a RISC-V toolchain accepted by build-elf.sh + build-elf.sh.
set -eu

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$HERE/../../.."
APPLETS="basename base64 cat clear cmp cp date dirname du echo env false file head id ls md5sum mkdir mv printf rev rm rmdir seq sort sum tail touch tr true uname wc whoami"

cd "$ROOT"

# Host syntax sanity check (without the RISC-V assembly part)
if command -v gcc >/dev/null 2>&1; then
    gcc -fsyntax-only -fno-builtin -Wall \
        res/apps/busybox/busybox.c res/apps/busybox/bb_file.c \
        res/apps/busybox/bb_crypto.c res/apps/busybox/bb_date.c \
        res/apps/busybox/bb_filetype.c
fi

./build-elf.sh \
    res/apps/busybox/busybox.c res/apps/busybox/bb_file.c \
    res/apps/busybox/bb_crypto.c res/apps/busybox/bb_date.c \
    res/apps/busybox/bb_filetype.c res/apps/busybox/bb_sys.s -stdlib \
    -o res/apps/busybox/busybox

rm -rf res/apps/busybox/applets
mkdir -p res/apps/busybox/applets
for t in $APPLETS; do
    cp -f res/apps/busybox/busybox "res/apps/busybox/applets/$t"
done

echo "OK: res/apps/busybox/busybox"
echo "    $(echo $APPLETS | wc -w) applets (copias do mesmo ELF) em res/apps/busybox/applets/"
