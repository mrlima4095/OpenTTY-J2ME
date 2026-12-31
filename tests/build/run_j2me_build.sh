#!/bin/sh
# JDK 8 release build test: runs build.sh --local (CLDC stubs from sdkcli.jar,
# ProGuard -microedition preverify) and verifies the produced jar/jad are 27.1
# and carry the full RISC-V emulator.
#
# Requires JDK 8, sdkcli.jar and ProGuard. This is slow and is therefore NOT
# part of the default test run.

set -e
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
cd "$ROOT"

[ -f sdkcli.jar ] || { echo "run_j2me_build: sdkcli.jar missing" >&2; exit 2; }

echo "== build.sh --local (JDK 8) =="
./build.sh --local

JAR="$ROOT/build/jdk8/OpenTTY.jar"
JAD="$ROOT/build/jdk8/OpenTTY.jad"
fails=0

# Version gate.
grep -q 'MIDlet-Version: 27.1' "$JAD" || { echo "FAIL: JAD MIDlet-Version != 27.1"; fails=1; }

# The Nokia-MIDlet-Background-Event attribute must not leak into the release
# manifest (it was removed from nbproject/project.properties in 1.18.2).
if grep -q 'Nokia-MIDlet-Background-Event' "$JAD"; then
    echo "FAIL: Nokia-MIDlet-Background-Event present in JAD"; fails=1
else
    echo "PASS: no Nokia-MIDlet-Background-Event in JAD"
fi

# Full emulator (not the lite stub): ELF class present.
if unzip -l "$JAR" | grep -q 'ELF.class'; then
    echo "PASS: ELF.class (full emulator) in jar"
else
    echo "FAIL: ELF.class missing from jar"; fails=1
fi

# Seed files that must ship (ramdisk, boot loader, lua core).
for resource in boot/config boot/initrd.img boot/vmlinuz bin/init etc/sources lib/libcore.so; do
    if unzip -l "$JAR" | grep -q "$resource"; then
        echo "PASS: $resource in jar"
    else
        echo "FAIL: $resource missing from jar"; fails=1
    fi
done

# /etc/sources seeded for the released appstore version.
if unzip -p "$JAR" etc/sources | grep -q 'version = "27.1"'; then
    echo "PASS: etc/sources seeds appstore 27.1"
else
    echo "FAIL: etc/sources is not 27.1"; fails=1
fi

echo "run_j2me_build: $([ "$fails" -eq 0 ] && echo ALL CHECKS PASSED || echo FAILED)"
exit "$fails"
