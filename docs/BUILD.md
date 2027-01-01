# Building OpenTTY from Source

This guide explains how to compile OpenTTY on a host with JDK 8 and what to
expect from each source tree.

## Build Environments

OpenTTY's canonical source lives in `src/` and is a **MIDlet** (CLDC-1.0 /
MIDP-2.0). The host build in `build.sh` uses JDK 8's `javac`
(`-source 1.4 -target 1.4`) against a CLDC bootclasspath generated from
`sdkcli.jar`'s `api/*.clazz` stubs, then preverifies with ProGuard
`-microedition`. The manifest, JAR and JAD names come from
`nbproject/project.properties`.

> **Why JDK 8:** CLDC 1.0 has `StringBuffer` but not `StringBuilder`, and only
> `javac` <= 8 emits `-source/-target 1.4` bytecode. `src/` is written in
> CLDC/Java 1.4 style (explicit boxing, unique switch-case locals, static
> helpers in the outer class, guarded `close()` in `finally`) so JDK 8 `javac`
> compiles it directly. `sdkcli.jar`'s built-in preverifier cannot handle the
> guarded `finally` block, so only its CLDC API stubs are used.

## Host Build (JDK 8)

### Requirements

- **JDK 8** (`javac 1.8.x`); auto-detected, or set `JAVA8_HOME` to its directory
- **`sdkcli.jar`** at the repository root (CLDC API stubs)
- **ProGuard** (`proguard-ant.jar`) for `-microedition` preverification; set
  `PROGUARD_JAR` if it is not found in one of the standard locations
- **`python3`**, **`unzip`**, and `jar` from JDK 8

### Usage

```bash
./build.sh                 # git pull --ff-only, then full build
./build.sh --local         # build the current working tree (no git pull)
./build.sh --local --lite  # lite jar (no RISC-V emulator, no LuaCanvas)
./build.sh --verbose       # show javac / ProGuard output
./build.sh --help          # show all flags
```

Environment overrides:

| Variable | Purpose |
|----------|---------|
| `JAVA8_HOME` | JDK 8 directory (when auto-detection fails) |
| `PROGUARD_JAR` | Path to `proguard-ant.jar` |
| `DEPLOY_DIR` | Deploy directory (default `/var/www/opentty/dist`) |
| `RUN_JAVA` | Java runtime used to invoke ProGuard |

### What the script does

1. Reads `nbproject/project.properties` and writes `build/manifest.mf` (CRLF)
   and the JAD header.
2. Copies `src/` into `build/jdk8/src/` (never mutating canonical sources);
   `--lite` swaps in `res/archive/elf/Lite.java` and runs `res/patch_lite.py`.
3. Builds a CLDC bootclasspath jar (`build/jdk8/api.jar`) from `sdkcli.jar`'s
   `api/*.clazz` stubs.
4. Compiles the Java sources with JDK 8 (`-source 1.4 -target 1.4`), stamps the
   class file version to Java 1.1 / CLDC 1.0 (`45.3`), and packages the jar.
5. Runs ProGuard `-microedition` to add CLDC StackMap attributes.
6. Verifies the manifest (and that lite builds contain no `ELF$1.class` or
   `LuaCanvas` classes), computes `MIDlet-Jar-Size`, and writes the JAD.
7. Copies the lite jar/jad to `dist/OpenTTY-lite.jar` / `.jad` and deploys the
   built jar/jad to `$DEPLOY_DIR` when that directory is writable.

## Output Files

After a successful build, check `build/jdk8/` (and `$DEPLOY_DIR`, normally
`/var/www/opentty/dist/`) for:

- **`OpenTTY.jar`** — the main executable application file
- **`OpenTTY.jad`** — the Java application descriptor

The `--lite` build additionally writes `dist/OpenTTY-lite.jar` and
`dist/OpenTTY-lite.jad`.

## Installation

### Method 1 — Direct (JAR)

1. Locate `OpenTTY.jar`.
2. Open / execute the JAR file.
3. Follow the device's installation prompts.
4. Launch OpenTTY from the applications menu.

### Method 2 — JAD

1. Some devices prefer installation via the descriptor.
2. Open `OpenTTY.jad`; the system handles the JAR automatically.

## Verification

- Find **OpenTTY** in your applications list.
- Launch it; you should reach the command prompt.
- On first run you'll be asked to create a username/password.

---

## On-Device Build (Alternative)

You can also compile directly on a Java ME handset:

- A J2ME-compatible device (MIDP-2.0, CLDC-1.0)
- The **J2ME SDK Mobile** — [download `SDK.jar`](http://opentty.fun/dl/SDK.jar)
- The **OpenTTY source** (the complete repository)
- A basic file manager to navigate the device directories

Download `SDK.jar` to the device, launch it, browse to the OpenTTY repository
directory, and press the **Build** button (hammer icon). The resulting
`OpenTTY.jar` / `OpenTTY.jad` appear in `dist/`.

## Desktop Development Shim

For fast iteration on a desktop JVM (JDK 17+), `pc/run.sh` boots the
unmodified `src/` MIDlet through the `pc/j2me` stubs; `pc/build-jar.sh` packs a
standalone desktop JAR (`dist/OpenTTY-desktop-27.1.jar`). See
[docs/RUNNER.md](RUNNER.md).

## Working on the Source

### Sanity-checking Lua scripts

Every Lua script in the repo should load cleanly. From the repository root:

```bash
lua -e "assert(loadfile('src/bin/lua'))"
lua -e "assert(loadfile('src/bin/pkg'))"
```

### Version and project configuration

- `nbproject/project.properties` holds the NetBeans J2ME configuration:
  - `MIDlet-Version: 27.1`
  - `MicroEdition-Configuration: CLDC-1.0`, `MicroEdition-Profile: MIDP-2.0`
  - JAR/JAD names `OpenTTY.jar` / `OpenTTY.jad` (read by `build.sh`)
- `src/OpenTTY.java` carries the build string (`2026-27.1-05x01`), and
  `res/build.txt` logs every build.
- `src/` is the canonical home for all runtime logic (`Lua.java`,
  `OpenTTY.java`, `ELF.java`, `LuaCanvas.java`).

---

## Build Numbering

OpenTTY uses a sub-versioning system tracked in `res/build.txt`. Each build
gets a unique number that increments globally across all versions.

### Format

```
[YEAR-VERSION-NNxMM] Short description
```

| Field | Example | Description |
|-------|---------|-------------|
| `YEAR` | `2027` | Year of the build |
| `VERSION` | `27.1` | MIDlet version at the time |
| `NN` | `05` | Block number (increments when `MM` wraps past 99) |
| `MM` | `01` | Build number within the block (1–99, no `00`) |

`MM` increments by one for each build and never skips ahead. When `MM` reaches
`99`, `NN` increments and `MM` resets to `1` (`04x99` → `05x01`).

### When to increment

The build number changes **only when a structural code change occurs**, such as:
- New subsystem or major feature (e.g. ELF emulator, multi-user, VFS rewrite)
- Architecture change in `Lua.java`, `OpenTTY.java`, or `ELF.java`
- New syscall, new global library, or breaking API change in Lua runtime
- File system layout changes

Minor fixes, new apps, documentation edits, and Lua script changes do **not**
increment the build number.

### Commit message convention

When incrementing the build number, use the format:

```
Build "<YEAR-VERSION-NNxMM>" - Short summary of the structural change
```

Example:

```
Build "2026-27.1-05x01" - RV32F/D floating-point emulation (-fp) and %f/%e/%g printf formatting
```

Add a matching entry at the end of `res/build.txt`:

```
[2026-27.1-05x01]	RV32F/D floating-point emulation (-fp) and %f/%e/%g printf formatting
```

---

## Troubleshooting

### Build Issues

- Confirm JDK 8 is installed and set `JAVA8_HOME` if auto-detection misses it.
- Confirm `sdkcli.jar` exists at the repository root (API stubs).
- Set `PROGUARD_JAR` if `proguard-ant.jar` cannot be found automatically.
- Run `./build.sh --verbose` to see the full `javac` / ProGuard output.
- Check available memory on the device.

### Installation Problems

- Try the alternative method (JAD vs JAR).
- Confirm the device supports MIDP-2.0 / CLDC-1.0.
- Check available storage space.

### Launch Failures

- Verify Java ME support on the device.
- Check application security permissions.
- Reinstall if startup keeps failing.
