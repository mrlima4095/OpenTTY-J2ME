#!/usr/bin/env bash
# build2.sh - builds the OpenTTY MIDlet jar/jad with JDK 8 javac (no sdkcli.jar).
#
# Unlike build.sh (which runs sdkcli.jar's embedded compiler), this script uses
# JDK 8's javac directly with a CLDC bootclasspath built from sdkcli.jar's
# api/*.clazz stubs, and preverifies with ProGuard -microedition. Manifest and
# jar/jad names are read from nbproject/project.properties exactly like
# sdkcli.jar does, and build/manifest.mf is written in the same CRLF format.
#
# WHY JDK 8:
#   CLDC 1.0 has StringBuffer but not StringBuilder, and only javac <= 8 can
#   emit -source/-target 1.4 bytecode (StringBuffer-based concatenation).
#   res/jdk8_compat.py applies the CLDC-safe rewrites that sdkcli's compiler
#   does implicitly (explicit boxing, switch-case local scope, outer static
#   helpers), to a work copy of src/ only.
#
# Usage:
#   ./build2.sh                 git pull --ff-only + full build
#   ./build2.sh --local         do not git pull; use the working tree
#   ./build2.sh --lite          build the lite jar (no RISC-V emulator,
#                               no LuaCanvas / graphics.canvas)
#   ./build2.sh --verbose       show javac / ProGuard output
#   ./build2.sh --local --lite  combine flags
#
# Env overrides: JAVA8_HOME, PROGUARD_JAR, DEPLOY_DIR, RUN_JAVA

set -euo pipefail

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
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "build2.sh: unknown flag '$arg' (use --lite, --local, or --verbose)" >&2; exit 2 ;;
    esac
done

[ "$LOCAL" -eq 1 ] || { echo "=> git pull --ff-only"; git pull --ff-only; }

# ---------------------------------------------------------------------------
# Locate JDK 8 (required for CLDC-compatible bytecode).
# ---------------------------------------------------------------------------
find_jdk8() {
    local p cand v
    for cand in \
        "${JAVA8_HOME:-}" \
        "$(/usr/libexec/java_home -v 1.8 2>/dev/null || true)" \
        /home/fetuber/jdk8u432-b06 \
        /usr/lib/jvm/java-8* \
        /usr/lib/jvm/temurin-8* \
        "$HOME/.sdkman/candidates/java/"8*; do
        if [ -n "$cand" ] && [ -x "$cand/bin/javac" ]; then
            v="$("$cand/bin/javac" -version 2>&1 || true)"
            case "$v" in *"1.8."*) echo "$cand"; return 0 ;; esac
        fi
    done
    return 1
}

JDK8="$(find_jdk8 || true)"
if [ -z "$JDK8" ]; then
    echo "build2.sh: JDK 8 not found (set JAVA8_HOME to its directory)" >&2
    exit 1
fi
JAVAC="$JDK8/bin/javac"
JAR_TOOL="$JDK8/bin/jar"
RUN_JAVA="${RUN_JAVA:-$(command -v java)}"
echo "=> JDK 8: $JDK8 ($("$JAVAC" -version 2>&1 | head -1))"

# ProGuard is only used as a CLDC preverifier (-microedition), so it can run
# on the system JDK. MIDPlay, Wattpad-J2ME and Pinterest-J2ME all ship it.
find_proguard() {
    local cand
    if [ -n "${PROGUARD_JAR:-}" ] && [ -f "$PROGUARD_JAR" ]; then
        echo "$PROGUARD_JAR"; return 0
    fi
    for cand in \
        "$ROOT/lib/proguard-ant.jar" \
        "$ROOT/../MIDPlay/lib/proguard-ant.jar" \
        "$HOME/MIDPlay/lib/proguard-ant.jar" \
        "$HOME/projects/J2ME/Wattpad-J2ME/lib/proguard-ant.jar" \
        "$HOME/projects/J2ME/Pinterest-J2ME/lib/proguard-ant.jar"; do
        if [ -f "$cand" ]; then echo "$cand"; return 0; fi
    done
    return 1
}
PROGUARD_JAR="$(find_proguard || true)"
if [ -z "$PROGUARD_JAR" ]; then
    echo "build2.sh: ProGuard not found (set PROGUARD_JAR to proguard-ant.jar)" >&2
    exit 1
fi

[ -f "$ROOT/sdkcli.jar" ] || { echo "build2.sh: sdkcli.jar not found (needed for API stubs)" >&2; exit 1; }
PROPS="$ROOT/nbproject/project.properties"
[ -f "$PROPS" ] || { echo "build2.sh: $PROPS not found" >&2; exit 1; }

BUILD="$ROOT/build/jdk8"
WORK_SRC="$BUILD/src"
COMPILED="$BUILD/compiled"
API_CLASSES="$BUILD/api-classes"
API_JAR="$BUILD/api.jar"
MANIFEST="$ROOT/build/manifest.mf"
UNSIGNED="$BUILD/unsigned.jar"
PG_CONFIG="$BUILD/preverify.pro"
rm -rf "$BUILD"
mkdir -p "$WORK_SRC" "$COMPILED" "$API_CLASSES" "$ROOT/dist"

run() {
    if [ "$VERBOSE" -eq 1 ]; then
        "$@"
    else
        "$@" >"$BUILD/last.log" 2>&1 || { cat "$BUILD/last.log" >&2; return 1; }
    fi
}

# ---------------------------------------------------------------------------
# Read nbproject/project.properties (sdkcli.jar-compatible semantics).
# Values of manifest.midlets / manifest.others contain literal "\n" separators.
# ---------------------------------------------------------------------------
echo "=> Read $PROPS"
python3 - "$PROPS" "$MANIFEST" "$BUILD/nbprops.tsv" <<'PY'
import sys

props = {}
with open(sys.argv[1], encoding="utf-8") as f:
    for raw in f:
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        props[k.strip()] = v.strip()

def lines_of(key):
    return [s.strip() for s in props.get(key, "").split("\\n") if s.strip()]

midlets = lines_of("manifest.midlets") or ["MIDlet-1: Main, , Main"]
others = lines_of("manifest.others") or [
    "MIDlet-Name: " + props.get("name", "OpenTTY"),
    "MIDlet-Vendor: Unknown",
    "MIDlet-Version: 1.0",
    "MicroEdition-Configuration: CLDC-1.0",
    "MicroEdition-Profile: MIDP-2.0",
]

def crlf(lines):
    return ("\r\n".join(lines) + "\r\n\r\n").encode("utf-8")

with open(sys.argv[2], "wb") as f:
    f.write(crlf(["Manifest-Version: 1.0"] + midlets + others))

with open(sys.argv[3], "w", encoding="utf-8") as f:
    f.write("\t".join([
        props.get("dist.jar", "OpenTTY.jar"),
        props.get("dist.jad", "OpenTTY.jad"),
        props.get("javac.encoding", "windows-1251"),
        props.get("jar.compress", "true"),
        props.get("javac.debug", "false"),
        props.get("javac.optimize", "false"),
        props.get("name", "OpenTTY"),
    ]) + "\n")
PY
IFS=$'\t' read -r DIST_JAR DIST_JAD ENCODING JAR_COMPRESS JAVAC_DEBUG JAVAC_OPTIMIZE APP_NAME < "$BUILD/nbprops.tsv"
echo "   name=$APP_NAME encoding=$ENCODING jar=$DIST_JAR jad=$DIST_JAD compress=$JAR_COMPRESS"

# ---------------------------------------------------------------------------
# Prepare a work copy of src/; never mutate the canonical sources.
# ---------------------------------------------------------------------------
cp -R "$ROOT/src/." "$WORK_SRC/"

if [ "$LITE" -eq 1 ]; then
    echo "=> Prepare lite sources (ELF stub, no LuaCanvas / graphics.canvas)"
    if grep -q "ELF Lite" "$WORK_SRC/ELF.java"; then
        WAS_LITE=1
    else
        WAS_LITE=0
        cp -f "$ROOT/res/archive/elf/Lite.java" "$WORK_SRC/ELF.java"
        sed -i 's/public static final boolean ELF_LITE = false;/public static final boolean ELF_LITE = true;/' \
            "$WORK_SRC/OpenTTY.java"
    fi
    python3 "$ROOT/res/jdk8_compat.py" "$WORK_SRC"
    python3 "$ROOT/res/patch_lite.py" "$WORK_SRC"
else
    python3 "$ROOT/res/jdk8_compat.py" "$WORK_SRC"
fi

# Copy non-Java resources (bin/, boot/, etc/, lib/, icon.png, ...) into output.
python3 - "$WORK_SRC" "$COMPILED" <<'PY'
import os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
for root, dirs, files in os.walk(src):
    for name in files:
        if name.endswith(".java"):
            continue
        p = os.path.join(root, name)
        rel = os.path.relpath(p, src)
        out = os.path.join(dst, rel)
        os.makedirs(os.path.dirname(out), exist_ok=True)
        shutil.copy2(p, out)
PY

# ---------------------------------------------------------------------------
# Build a CLDC bootclasspath jar from sdkcli.jar's api/*.clazz stubs.
# ---------------------------------------------------------------------------
echo "=> Extract CLDC API stubs from sdkcli.jar"
python3 - "$ROOT/sdkcli.jar" "$API_CLASSES" <<'PY'
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    for entry in z.namelist():
        if entry.startswith("api/") and entry.endswith(".clazz"):
            out = os.path.join(sys.argv[2], entry[4:-6] + ".class")
            os.makedirs(os.path.dirname(out), exist_ok=True)
            with open(out, "wb") as f:
                f.write(z.read(entry))
PY
run "$JAR_TOOL" cf "$API_JAR" -C "$API_CLASSES" .

# ---------------------------------------------------------------------------
# Compile with JDK 8, -source/-target 1.4, CLDC bootclasspath.
# ---------------------------------------------------------------------------
DEBUG_FLAG="-g:none"
[ "$JAVAC_DEBUG" = "true" ] && DEBUG_FLAG="-g"
OPT_FLAG=""
[ "$JAVAC_OPTIMIZE" = "true" ] && OPT_FLAG="-O"
find "$WORK_SRC" -name '*.java' > "$BUILD/sources.txt"
echo "=> Compile $(wc -l < "$BUILD/sources.txt" | tr -d ' ') source files (JDK 8, -source/-target 1.4)"
run "$JAVAC" -Xlint:-options -encoding "$ENCODING" -source 1.4 -target 1.4 \
    $DEBUG_FLAG $OPT_FLAG -bootclasspath "$API_JAR" \
    -d "$COMPILED" @"$BUILD/sources.txt"

# Match sdkcli's CLDC 1.0 class file version (45.3) before preverification.
python3 - "$COMPILED" <<'PY'
import glob, os, sys
for f in glob.glob(os.path.join(sys.argv[1], "**", "*.class"), recursive=True):
    with open(f, "rb") as fp:
        data = bytearray(fp.read())
    assert data[:4] == b"\xca\xfe\xba\xbe", f
    data[4:8] = b"\x00\x03\x00\x2d"  # Java 1.1 / CLDC 1.0
    with open(f, "wb") as fp:
        fp.write(data)
PY

JAR_FLAGS="cfm"
[ "$JAR_COMPRESS" = "true" ] || JAR_FLAGS="cfm0"
run "$JAR_TOOL" "$JAR_FLAGS" "$UNSIGNED" "$MANIFEST" -C "$COMPILED" .

# ---------------------------------------------------------------------------
# Preverify for CLDC (adds StackMap attributes, matching sdkcli.jar's nz stage).
# ---------------------------------------------------------------------------
echo "=> ProGuard -microedition (CLDC preverify)"
FINAL_JAR="$BUILD/$DIST_JAR"
cat > "$PG_CONFIG" <<EOF
-injars "$UNSIGNED"
-outjars "$FINAL_JAR"
-libraryjars "$API_JAR"
-microedition
-dontshrink
-dontoptimize
-dontobfuscate
-dontwarn
-ignorewarnings
-keep public class * { *; }
EOF
run "$RUN_JAVA" -cp "$PROGUARD_JAR" proguard.ProGuard @"$PG_CONFIG"

# ---------------------------------------------------------------------------
# Sanity checks + application descriptor (JAD).
# ---------------------------------------------------------------------------
JAR_LIST="$(unzip -l "$FINAL_JAR")"
if [ "$LITE" -eq 1 ]; then
    case "$JAR_LIST" in
        *'ELF$1.class'*) echo "build2.sh: ERROR - ELF\$1.class leaked into the lite jar" >&2; exit 2 ;;
    esac
    case "$JAR_LIST" in
        *LuaCanvas*) echo "build2.sh: ERROR - LuaCanvas class leaked into the lite jar" >&2; exit 2 ;;
    esac
fi
JAR_MANIFEST="$(unzip -p "$FINAL_JAR" META-INF/MANIFEST.MF)"
case "$JAR_MANIFEST" in
    *'MIDlet-1:'*) ;;
    *) echo "build2.sh: ERROR - manifest missing MIDlet-1" >&2; exit 2 ;;
esac

FINAL_JAD="$BUILD/$DIST_JAD"
JAR_SIZE="$(wc -c < "$FINAL_JAR" | tr -d ' ')"
python3 - "$MANIFEST" "$FINAL_JAD" "$DIST_JAR" "$JAR_SIZE" <<'PY'
import sys
manifest, jad, jar_name, size = sys.argv[1:]
with open(manifest, "rb") as f:
    data = f.read()
with open(jad, "wb") as f:
    f.write(data)
    f.write(("MIDlet-Jar-URL: %s\r\nMIDlet-Jar-Size: %s\r\n" % (jar_name, size)).encode("utf-8"))
PY
echo "=> Built $FINAL_JAR ($JAR_SIZE bytes) and $FINAL_JAD"

# ---------------------------------------------------------------------------
# Deploy (mirrors build.sh: lite is served as OpenTTY.jar in DEPLOY_DIR).
# ---------------------------------------------------------------------------
DEPLOY_DIR="${DEPLOY_DIR:-/var/www/opentty/dist}"
if [ "$LITE" -eq 1 ]; then
    cp -f "$FINAL_JAR" "$ROOT/dist/OpenTTY-lite.jar"
    cp -f "$FINAL_JAD" "$ROOT/dist/OpenTTY-lite.jad"
    echo "=> local lite copy: dist/OpenTTY-lite.jar / dist/OpenTTY-lite.jad"
fi
if [ -d "$DEPLOY_DIR" ] && [ -w "$DEPLOY_DIR" ]; then
    cp -f "$FINAL_JAR" "$DEPLOY_DIR/OpenTTY.jar"
    cp -f "$FINAL_JAD" "$DEPLOY_DIR/OpenTTY.jad"
    echo "=> deployed to $DEPLOY_DIR/OpenTTY.jar"
else
    echo "=> skip deploy ($DEPLOY_DIR is not writable)"
fi
