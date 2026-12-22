#!/bin/bash
# OpenTTY - swap_lite.sh
# Toggles src/ELF.java between the full RISC-V emulator and the lite stub
# (which validates the ELF and reports that the emulator is absent).
#
# Usage: res/swap_lite.sh
#   - If src/ELF.java is the full emulator -> switch to the lite stub
#   - If src/ELF.java is the lite stub     -> restore the full emulator

set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FULL="$ROOT/src/ELF.java"
STUB="$ROOT/res/archive/elf/Lite.java"      # lite stub
SAVE="$ROOT/res/archive/elf/Full.java"      # full emulator backup
MIDLET="$ROOT/src/OpenTTY.java"

[ -f "$FULL" ] || { echo "swap_lite: $FULL not found"; exit 1; }
[ -f "$STUB" ] || { echo "swap_lite: $STUB not found"; exit 1; }

# The "ELF Lite" marker exists only in the stub.
if grep -q "ELF Lite" "$FULL"; then
    # src/ELF.java is the stub -> restore the full emulator
    [ -f "$SAVE" ] || { echo "swap_lite: full backup missing ($SAVE). Copy the full ELF.java there."; exit 1; }
    cp -f "$SAVE" "$FULL"
    sed -i 's/public static final boolean ELF_LITE = true;/public static final boolean ELF_LITE = false;/' "$MIDLET"
    echo "swap_lite: full RISC-V emulator restored in src/ELF.java"
else
    # src/ELF.java is the emulator -> switch to the stub
    cp -f "$FULL" "$SAVE"
    cp -f "$STUB" "$FULL"
    sed -i 's/public static final boolean ELF_LITE = false;/public static final boolean ELF_LITE = true;/' "$MIDLET"
    echo "swap_lite: lite ELF stub active in src/ELF.java (emulator saved in $SAVE)"
fi
