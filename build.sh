#!/bin/sh
# build.sh - builds the OpenTTY MIDlet jar/jad with sdkcli.jar.
#
# Usage:
#   ./build.sh                 git pull --ff-only + build as-is
#   ./build.sh --local         do not git pull; use the working tree
#   ./build.sh --lite          build the lite jar (no RISC-V emulator,
#                               no LuaCanvas / graphics.canvas) and restore
#                               the full sources afterwards
#   ./build.sh --verbose       pass --verbose to sdkcli.jar
#   ./build.sh --local --lite  combine flags

set -e

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
cd "$ROOT"

LITE=0
LOCAL=0
VERBOSE=0
for arg in "$@"; do
    case "$arg" in
        --lite)    LITE=1 ;;
        --local)   LOCAL=1 ;;
        --verbose) VERBOSE=1 ;;
        *) echo "build.sh: unknown flag '$arg' (use --lite, --local, or --verbose)" >&2; exit 2 ;;
    esac
done
SDK_VERBOSE=""
[ "$VERBOSE" -eq 1 ] && SDK_VERBOSE="--verbose"

[ "$LOCAL" -eq 1 ] || { echo "=> git pull --ff-only"; git pull --ff-only; }

# The "ELF Lite" marker exists only in res/archive/elf/Lite.java.
if grep -q "ELF Lite" "$ROOT/src/ELF.java"; then
    WAS_LITE=1
else
    WAS_LITE=0
fi

# Ensure the requested source layout (swap_lite.sh toggles ELF.java and ELF_LITE).
if [ "$LITE" -eq 1 ] && [ "$WAS_LITE" -eq 0 ]; then
    echo "=> activating lite ELF stub"
    "$ROOT/res/swap_lite.sh"
fi
if [ "$LITE" -eq 0 ] && [ "$WAS_LITE" -eq 1 ]; then
    echo "=> restoring full RISC-V emulator (was in lite mode)"
    "$ROOT/res/swap_lite.sh"
fi

if [ "$LITE" -eq 1 ]; then
    # Build from a temporary root so src/ stays canonical: LuaCanvas.java is
    # removed and the canvas API is stripped from the work copy of Lua.java.
    LITE_ROOT="$ROOT/build/lite-root"
    rm -rf "$LITE_ROOT"
    mkdir -p "$LITE_ROOT/src" "$LITE_ROOT/nbproject"
    cp -R "$ROOT/src/." "$LITE_ROOT/src/"
    cp -f "$ROOT/nbproject/project.properties" "$LITE_ROOT/nbproject/"
    python3 "$ROOT/res/patch_lite.py" "$LITE_ROOT/src"
    java -jar "$ROOT/sdkcli.jar" $SDK_VERBOSE "$LITE_ROOT" OpenTTY.jar OpenTTY.jad
else
    # sdkcli compiles/preverifies inside build/ but never cleans it: stale
    # classes (e.g. ELF$1 from the full emulator) would leak into lite jars.
    rm -rf "$ROOT/build/compiled" "$ROOT/build/preverified"
    java -jar "$ROOT/sdkcli.jar"  "$ROOT/" OpenTTY.jar OpenTTY.jad $SDK_VERBOSE
fi

# Sanity checks for the lite jar: neither the full emulator nor LuaCanvas
# may leak into it.
if [ "$LITE" -eq 1 ]; then
    if unzip -l "$LITE_ROOT/dist/OpenTTY.jar" | grep -q 'ELF\$1.class'; then
        echo "build.sh: ERROR - ELF\$1.class leaked into the lite jar" >&2
        exit 2
    fi
    if unzip -l "$LITE_ROOT/dist/OpenTTY.jar" | grep -q 'LuaCanvas'; then
        echo "build.sh: ERROR - LuaCanvas class leaked into the lite jar" >&2
        exit 2
    fi
fi

if [ "$LITE" -eq 1 ]; then
    mkdir -p "$ROOT/dist"
    cp "$LITE_ROOT"/dist/OpenTTY.jar "$ROOT/dist/OpenTTY-lite.jar"
    cp "$LITE_ROOT"/dist/OpenTTY.jad "$ROOT/dist/OpenTTY-lite.jad"
    echo "=> lite dist copied to $ROOT/dist/OpenTTY-lite.jar (not deployed to /var/www/opentty/dist)"
else
    mv "$ROOT"/dist/OpenTTY.* /var/www/opentty/dist
    echo "=> dist copied to /var/www/opentty/dist"
fi

# Never leave the tree in lite mode without an explicit future request.
if [ "$LITE" -eq 1 ] && [ "$WAS_LITE" -eq 0 ]; then
    cd "$ROOT"
    echo "=> restoring full RISC-V emulator"
    "$ROOT/res/swap_lite.sh"
fi

if [ "$LITE" -eq 1 ]; then rm -rf "$LITE_ROOT"; fi
