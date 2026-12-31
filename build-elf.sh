#!/bin/bash
# build-elf.sh - Build .s/.S (and optionally .c) sources into a RISC-V RV32IM(FD)
# ELF for the OpenTTY emulator (src/ELF.java, EM_RISCV 243).
#
# The emulator requires ET_EXEC, ELFCLASS32, little-endian, EM_RISCV (243),
# no C extension, static, and an entry point below 1 MB (guest RAM is a
# byte[1MB]). The core implements RV32I + M (mul/div) and, with -fp,
# RV32F/D floating point (fadd.s/d, fmul, fdiv, fsqrt, FMA, conversions,
# comparisons, flw/fsw/fld/fsd).
#
# Usage:
#   ./build-elf.sh program.s                 -> ./program
#   ./build-elf.sh a.s b.s -o app            -> ./app
#   ./build-elf.sh app.c -T 0x8000           -> .text starts at 0x8000
#   ./build-elf.sh float.c -fp -stdlib       -> enable RV32F/D instructions
#   CROSS=riscv64-unknown-elf- ./build-elf.sh x.s
#
#   ./build-elf.sh app.s -lib                -> link with res/lib/lib32.s
#                                              (program defines main; the lib
#                                              provides _start/puts/printf/...)
#   ./build-elf.sh demo.c -stdlib            -> link with res/lib/libc.s:
#                                              RISC-V wrappers (t0/t1 LIB_MAGIC;
#                                              ecall -> LIB in the emulator,
#                                              preserving a7 for varargs).
#                                              Supports printf/sprintf/malloc/
#                                              free/memcpy/64-bit division/etc.
#
# Options:
#   -o <file>      final ELF name (default: basename of first source)
#   -T <addr>      .text start address (default 0x10000)
#   -fp            enable RV32F/D floating-point instructions (rv32imfd)
#   -lib           include res/lib/lib32.s (RV32I asm stdlib + syscalls)
#   -stdlib        include res/lib/libc.s (LIB_* wrappers via ecall)
#   -shared        build a shared object (ET_DYN, .so) instead of an executable
#   -entry <sym>   entry symbol (default _start)
#   -keep          keep intermediate .o files
#   -h             show this help

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB32="$HERE/res/lib/lib32.s"
LIBC="$HERE/res/lib/libc.s"

TEXT=""
ENTRY="_start"
USE_LIB=0
USE_STDLIB=0
SHARED=0
KEEP=0
MARCH="rv32im"
OUTPUT=""
INPUTS=()

usage() { sed -n '2,33p' "$0"; exit 0; }

# --- locate the RISC-V toolchain (binutils) ---------------------------------
pick_toolchain() {
    for p in "${CROSS:-}" riscv64-unknown-elf- riscv64-unknown-linux-gnu- riscv64-linux-gnu- riscv32-unknown-elf-; do
        [ -z "$p" ] && continue
        if command -v "${p}as" >/dev/null 2>&1; then
            AS="${p}as"; LD="${p}ld"
            GCC=""; command -v "${p}gcc" >/dev/null 2>&1 && GCC="${p}gcc"
            READELF="${p}readelf"; command -v "$READELF" >/dev/null 2>&1 || READELF=""
            ASFLAGS=(-march="$MARCH" -mabi=ilp32)
            LDFLAGS=(-m elf32lriscv)
            return 0
        fi
    done
    echo "Error: RISC-V toolchain not found." >&2
    echo "Install: sudo apt install gcc-riscv64-unknown-elf (or riscv64-linux-gnu)" >&2
    exit 1
}

# --- validate the ELF header against src/ELF.java requirements --------------
validate_elf() {
    local f="$1" et="${2:-2}"
    command -v python3 >/dev/null 2>&1 || { echo "Warning: python3 absent; skipping validation." >&2; return 0; }
    python3 - "$f" "$et" <<'PY'
import struct, sys
b = open(sys.argv[1], 'rb').read(64)
want = int(sys.argv[2])
err = []
if b[0:4] != b'\x7fELF':  err.append("non-ELF magic")
if b[4] != 1:             err.append("ei_class!=ELFCLASS32")
if b[5] != 1:             err.append("ei_data!=LSB (little-endian)")
if struct.unpack('<H', b[16:18])[0] != want: err.append("e_type!=ET_%s" % ("DYN" if want == 3 else "EXEC"))
if struct.unpack('<H', b[18:20])[0] != 243: err.append("e_machine!=EM_RISCV (243)")
entry = struct.unpack('<I', b[24:28])[0]
if err:
    print("Validation failed:", ", ".join(err)); sys.exit(1)
print("OK: ELF32 LE, ET_%s, EM_RISCV (243)" % ("DYN" if want == 3 else "EXEC"))
print("e_entry (initial PC): 0x%.8x" % entry)
if want == 2 and entry >= 0x100000:
    print("WARNING: entry outside the emulator's 1MB RAM (>=0x100000); it will not run."); sys.exit(1)
PY
    if [ -n "$READELF" ]; then "$READELF" -h -l "$f" | sed -n '1,40p'; fi
}

# --- option parsing ----------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage ;;
        -o) shift; OUTPUT="$1" ;;
        -T) shift; TEXT="$1" ;;
        -fp) MARCH="rv32imfd" ;;
        -lib) USE_LIB=1 ;;
        -stdlib) USE_STDLIB=1 ;;
        -shared) SHARED=1 ;;
        -entry) shift; ENTRY="$1" ;;
        -keep) KEEP=1 ;;
        *) INPUTS+=("$1") ;;
    esac
    shift
done

[ ${#INPUTS[@]} -eq 0 ] && { echo "Usage: $0 <program.s> [more.s ...] [-o out] [-T addr] [-fp] [-lib|-stdlib]" >&2; exit 2; }

pick_toolchain

[ -z "$OUTPUT" ] && OUTPUT="$(basename "${INPUTS[0]}")"
case "$OUTPUT" in
    *.s|*.S|*.c|*.o) OUTPUT="${OUTPUT%.*}" ;;
esac

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

OBJS=()
LIBFLAGS=()

# Emulator libc.s runtime (stdlib via LIB_* + ecall) before program sources
if [ "$USE_STDLIB" -eq 1 ]; then
    [ "$USE_LIB" -eq 1 ] && { echo "Error: -lib and -stdlib are mutually exclusive." >&2; exit 1; }
    [ -f "$LIBC" ] || { echo "Error: $LIBC does not exist (-stdlib needs it)." >&2; exit 1; }
    "$AS" "${ASFLAGS[@]}" -o "$WORK/0.o" "$LIBC"
    OBJS+=("$WORK/0.o")
fi

# lib32.s runtime before program sources (its _start calls main)
if [ "$USE_LIB" -eq 1 ]; then
    [ -f "$LIB32" ] || { echo "Error: $LIB32 does not exist (-lib needs it)." >&2; exit 1; }
    awk 'BEGIN{drop=0} /^main:/{drop=1} !drop{print}' "$LIB32" > "$WORK/lib32.lib.s"
    "$AS" "${ASFLAGS[@]}" -o "$WORK/0.o" "$WORK/lib32.lib.s"
    OBJS+=("$WORK/0.o")
fi

n=1
for src in "${INPUTS[@]}"; do
    [ -f "$src" ] || { echo "Error: source '$src' not found." >&2; exit 1; }
    case "$src" in
        *.so)
            libdir="$(dirname "$src")"; libbase="$(basename "$src")"; libname="${libbase%.so}"
            [ "${libname:0:3}" = "lib" ] && libname="${libname:3}"
            [ "$libdir" = "." ] && libdir="$PWD"
            LIBFLAGS+=("-L" "$libdir" "-l$libname")
            n=$((n + 1)); continue ;;
        *.S|*.sx)
            if [ -n "$GCC" ]; then
                "$GCC" -march="$MARCH" -mabi=ilp32 -x assembler-with-cpp -c -o "$WORK/$n.o" "$src"
            else
                cpp -P "$src" | "$AS" "${ASFLAGS[@]}" -o "$WORK/$n.o" -
            fi ;;
        *.s)
            "$AS" "${ASFLAGS[@]}" -o "$WORK/$n.o" "$src" ;;
        *.c)
            [ -n "$GCC" ] || { echo "Error: need ${AS%as}gcc to compile .c." >&2; exit 1; }
            if [ "$SHARED" -eq 1 ]; then
                "$GCC" -march="$MARCH" -mabi=ilp32 -fPIC -nostdlib -static -fno-builtin -c -o "$WORK/$n.o" "$src"
            else
                "$GCC" -march="$MARCH" -mabi=ilp32 -nostdlib -static -fno-builtin -c -o "$WORK/$n.o" "$src"
            fi ;;
        *) echo "Error: unsupported extension in '$src' (use .s/.S/.sx/.c)." >&2; exit 1 ;;
    esac
    OBJS+=("$WORK/$n.o")
    n=$((n + 1))
done

if [ -z "$TEXT" ]; then
    if [ "$SHARED" -eq 1 ] || [ ${#LIBFLAGS[@]} -gt 0 ]; then TEXT="0x20000"; else TEXT="0x10000"; fi
fi

if [ "$SHARED" -eq 1 ]; then
    "$LD" "${LDFLAGS[@]}" -shared --hash-style=sysv --no-as-needed -Ttext="$TEXT" -o "$OUTPUT" "${OBJS[@]}" "${LIBFLAGS[@]}"
else
    # The emulator resolves DT_NEEDED itself; an ELF interpreter is neither
    # available nor useful and would overlap .text at the fixed guest address.
    "$LD" "${LDFLAGS[@]}" -Ttext="$TEXT" --no-dynamic-linker --no-as-needed --allow-shlib-undefined --entry="$ENTRY" -o "$OUTPUT" "${OBJS[@]}" "${LIBFLAGS[@]}"
fi

if [ "$KEEP" -eq 1 ]; then cp "$WORK"/*.o "$(dirname "$OUTPUT")/" && echo "Preserved .o files in: $(dirname "$OUTPUT")/"; fi

if [ "$SHARED" -eq 1 ]; then
    echo "Built: $OUTPUT (shared object)"
    validate_elf "$OUTPUT" 3
else
    echo "Built: $OUTPUT"
    validate_elf "$OUTPUT" 2
fi
