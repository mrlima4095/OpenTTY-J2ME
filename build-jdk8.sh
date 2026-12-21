#!/usr/bin/env bash
# build-jdk8.sh — Build OpenTTY (standalone MIDlet) with JDK 8, like MIDPlay.
#
# Produces dist/OpenTTY.jar + dist/OpenTTY.jad (CLDC 1.1 / MIDP 2.0).
#
# Why JDK 8: javac -source/-target 1.4 keeps string concat on StringBuffer
# (CLDC has no StringBuilder) and ProGuard -microedition adds preverification.

set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
cd "$ROOT"

VERSION="1.19.1"
BUILD_DIR="build/jdk8"
COMPILED_DIR="$BUILD_DIR/compiled"
DIST_DIR="dist"
DEPLOY_DIR="${DEPLOY_DIR:-/var/www/opentty/dist}"

# Reuse MIDPlay's J2ME bootclasspath/proguard when available (same host).
MIDPLAY_LIB="${MIDPLAY_LIB:-/home/fetuber/MIDPlay/lib}"
BOOTCP="${BOOTCP:-$MIDPLAY_LIB/cldc_1.1.jar:$MIDPLAY_LIB/midp_2.0.jar:$MIDPLAY_LIB/jsr75_1.0.jar}"
PROGUARD_JAR="${PROGUARD_JAR:-$MIDPLAY_LIB/proguard-ant.jar}"
RUN_JAVA="${RUN_JAVA:-$(command -v java)}"

find_jdk8() {
  if [ -n "${JAVA8_HOME:-}" ] && [ -x "$JAVA8_HOME/bin/javac" ]; then
    echo "$JAVA8_HOME"; return 0
  fi
  local cand
  for cand in \
      /home/fetuber/jdk8u432-b06 \
      /usr/lib/jvm/temurin-8* \
      "$HOME/.sdkman/candidates/java/"*; do
    if [ -x "$cand/bin/javac" ] && "$cand/bin/javac" -version 2>&1 | grep -q '1\.8'; then
      echo "$cand"; return 0
    fi
  done
  return 1
}

JDK8="$(find_jdk8 || true)"
if [ -z "$JDK8" ]; then
  echo "✗ JDK 8 not found. Set JAVA8_HOME." >&2
  exit 1
fi
JAVAC="$JDK8/bin/javac"
JAR_TOOL="$JDK8/bin/jar"
echo "• JDK 8 : $JDK8 ($("$JAVAC" -version 2>&1))"

for f in "$PROGUARD_JAR"; do
  if [ ! -f "$f" ]; then echo "✗ Missing $f" >&2; exit 1; fi
done

manifest_body() {
  cat <<EOF
Manifest-Version: 1.0
MIDlet-1: OpenTTY,/icon.png,OpenTTY
MIDlet-Name: OpenTTY
MIDlet-Vendor: Mr Lima
MIDlet-Version: $VERSION
MicroEdition-Configuration: CLDC-1.0
MicroEdition-Profile: MIDP-2.0
MIDlet-Description: Terminal Emulator for J2ME
MIDlet-Icon: /icon.png
MIDlet-Info-URL: https://github.com/mrlima4095/OpenTTY-J2ME
MIDlet-Proxy: http://opentty.fun/proxy.php?
LGE-MIDlet-Allowed-background: YES
LGE-MIDlet-Exit: MINIMIZE
MIDlet-Permissions: javax.microedition.io.Connector.socket, javax.microedition.io.Connector.serversocket
EOF
}

echo "• Clean"
rm -rf "$BUILD_DIR"; mkdir -p "$COMPILED_DIR" "$DIST_DIR"

echo "• Collect sources"
find src -maxdepth 1 -name '*.java' | sort > "$BUILD_DIR/sources.txt"
echo "    $(wc -l < "$BUILD_DIR/sources.txt" | tr -d ' ') Java files"

echo "• Compile (JDK 8, -source/-target 1.4, CLDC+MIDP+JSR-75 bootclasspath)"
"$JAVAC" -encoding UTF-8 -source 1.4 -target 1.4 -g:none \
  -bootclasspath "$BOOTCP" \
  -d "$COMPILED_DIR" @"$BUILD_DIR/sources.txt"

echo "• Package dist/OpenTTY_midlet.jar"
manifest_body > "$BUILD_DIR/MANIFEST.MF"
# classes + resources (bin/boot/etc/lib/icon.png and any other src assets), no .java
"$JAR_TOOL" cfm "$DIST_DIR/OpenTTY_midlet.jar" "$BUILD_DIR/MANIFEST.MF" -C "$COMPILED_DIR" .
for d in bin boot etc lib; do
  if [ -d "src/$d" ]; then "$JAR_TOOL" uf "$DIST_DIR/OpenTTY_midlet.jar" -C src "$d"; fi
done
if [ -f src/icon.png ]; then "$JAR_TOOL" uf "$DIST_DIR/OpenTTY_midlet.jar" -C src icon.png; fi

echo "• ProGuard (shrink + obfuscate + -microedition preverify) → dist/OpenTTY.jar"
cat > "$BUILD_DIR/proguard.pro" <<PRO
-injars      $ROOT/$DIST_DIR/OpenTTY_midlet.jar
-outjars     $ROOT/$DIST_DIR/OpenTTY.jar
-libraryjars $BOOTCP
-microedition
-overloadaggressively
-repackageclasses ''
-allowaccessmodification
-dontusemixedcaseclassnames
-dontnote
-printmapping $ROOT/$BUILD_DIR/obfuscation-map.txt

-keep public class * extends javax.microedition.midlet.MIDlet
PRO
"$RUN_JAVA" -cp "$PROGUARD_JAR" proguard.ProGuard @"$BUILD_DIR/proguard.pro"

if [ ! -f "$DIST_DIR/OpenTTY.jar" ]; then
  echo "✗ ProGuard did not produce dist/OpenTTY.jar" >&2
  exit 1
fi

echo "• Write dist/OpenTTY.jad"
JAR_SIZE="$(wc -c < "$DIST_DIR/OpenTTY.jar" | tr -d ' ')"
{
  manifest_body | grep -v '^Manifest-Version:'
  echo "MIDlet-Jar-URL: OpenTTY.jar"
  echo "MIDlet-Jar-Size: $JAR_SIZE"
} > "$DIST_DIR/OpenTTY.jad"

if [ -d "$DEPLOY_DIR" ] && [ -w "$DEPLOY_DIR" ]; then
  echo "• Deploy → $DEPLOY_DIR"
  cp "$DIST_DIR/OpenTTY.jar" "$DIST_DIR/OpenTTY.jad" "$DEPLOY_DIR/"
else
  echo "• Skip deploy ($DEPLOY_DIR is not a writable directory)"
fi

echo
echo "✓ Done."
echo "    dist/OpenTTY.jar  ($(du -h "$DIST_DIR/OpenTTY.jar" | cut -f1), $JAR_SIZE bytes)"
echo "    dist/OpenTTY.jad"
