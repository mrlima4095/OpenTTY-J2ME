#!/usr/bin/env python3
"""Prepare a work copy of src/ for a JDK 8 (-source/-target 1.4) build.

sdkcli.jar ships a Java compiler that accepts Java 5+ conveniences (autoboxing,
sibling switch-case locals with the same name, static members in inner classes)
while emitting CLDC 1.0 bytecode. JDK 8's javac is stricter at -source 1.4, so
this script applies the equivalent CLDC-safe rewrites to a *copy* of src/.
Nothing in src/ itself is modified.

Usage: res/jdk8_compat.py <work-src-dir>
"""
import os
import re
import sys

WORK = sys.argv[1]


def read(name):
    with open(os.path.join(WORK, name), "r", encoding="windows-1251") as f:
        return f.read()


def write(name, text):
    with open(os.path.join(WORK, name), "w", encoding="windows-1251", newline="") as f:
        f.write(text)


def replace(text, old, new, count=1):
    found = text.count(old)
    assert found == count, "expected %d occurrence(s), found %d of: %s" % (count, found, old[:90])
    return text.replace(old, new)


# ---------------------------------------------------------------------------
# Identifier renamer: skips comments, string/char literals and `.name` access.
# ---------------------------------------------------------------------------
def tokens(text):
    """Yield (start, end, is_code) segments; only code segments can be renamed."""
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i)
            j = n if j < 0 else j
            yield (i, j, False)
            i = j
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            yield (i, j, False)
            i = j
        elif c == '"' or c == "'":
            q, j = c, i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                    continue
                if text[j] == q:
                    j += 1
                    break
                j += 1
            yield (i, j, False)
            i = j
        else:
            yield (i, i + 1, True)
            i += 1


def rename_in_span(text, start, end, name, new_name):
    """Rename whole-word `name` inside [start, end), excluding `.name`."""
    pattern = re.compile(r"(?<![\w.])" + re.escape(name) + r"\b")
    # Merge adjacent code characters into runs so multi-char names can match.
    runs = []
    for a, b, is_code in tokens(text):
        if is_code and runs and runs[-1][1] == a and runs[-1][2]:
            runs[-1] = (runs[-1][0], b, True)
        else:
            runs.append((a, b, is_code))
    out = []
    pos = 0
    for a, b, is_code in runs:
        seg_start = max(a, start)
        seg_end = min(b, end)
        if is_code and seg_start < seg_end:
            out.append(text[pos:seg_start])
            if text[a:seg_start].endswith("."):
                out.append(text[seg_start:seg_end])
            else:
                out.append(pattern.sub(new_name, text[seg_start:seg_end]))
            pos = seg_end
    out.append(text[pos:])
    return "".join(out)


def line_offsets(text):
    offs = [0]
    for line in text.splitlines(True):
        offs.append(offs[-1] + len(line))
    return offs


def rename_lines(text, first, last, name, new_name):
    """Rename in a 1-based inclusive line range."""
    offs = line_offsets(text)
    assert 1 <= first <= last < len(offs), "bad line range %d-%d" % (first, last)
    return rename_in_span(text, offs[first - 1], offs[last], name, new_name)


def innermost_block_span(text, line_no):
    """Span of the innermost {...} block containing the given 1-based line."""
    offs = line_offsets(text)
    line = text.splitlines()[line_no - 1]
    pos = offs[line_no - 1] + (len(line) - len(line.lstrip()))
    mask = [" "] * len(text)
    for a, b, is_code in tokens(text):
        if is_code:
            for k in range(a, b):
                mask[k] = text[k]
    clean = "".join(mask)
    stack = []
    for i, ch in enumerate(clean[:pos]):
        if ch == "{":
            stack.append(i)
        elif ch == "}":
            if stack:
                stack.pop()
    assert stack, "no enclosing block for line %d" % line_no
    start = stack[-1]
    depth = 0
    for i in range(start, len(clean)):
        if clean[i] == "{":
            depth += 1
        elif clean[i] == "}":
            depth -= 1
            if depth == 0:
                return start, i + 1
    raise AssertionError("unbalanced braces near line %d" % line_no)


def rename_block(text, decl_line, name, new_name):
    a, b = innermost_block_span(text, decl_line)
    return rename_in_span(text, a, b, name, new_name)


# ---------------------------------------------------------------------------
# ELF.java: Hashtable.remove(Object)
# ---------------------------------------------------------------------------
elf = read("ELF.java")
if "fileDescriptors.remove(fd);" in elf:
    elf = replace(elf, "fileDescriptors.remove(fd);", "fileDescriptors.remove(new Integer(fd));")
    write("ELF.java", elf)

# ---------------------------------------------------------------------------
# OpenTTY.java: Hashtable.put(Object, Object), duplicate cfg declaration
# ---------------------------------------------------------------------------
main = read("OpenTTY.java")
main = replace(main, '            String cfg = read("/boot/grub.cfg", globals);',
                      '            cfg = read("/boot/grub.cfg", globals);')
main = replace(main, 'userID.put(username, 1000);', 'userID.put(username, new Integer(1000));')
main = replace(main, 'finally { out.close(); fs.close(); }',
                      'finally { try { if (out != null) { out.close(); } } catch (Exception e) { } '
                      'try { if (fs != null) { fs.close(); } } catch (Exception e) { } }')
write("OpenTTY.java", main)

# ---------------------------------------------------------------------------
# Lua.java
# ---------------------------------------------------------------------------
lua = read("Lua.java")

# Duplicate local declarations in sibling switch cases / blocks.
# Line numbers below refer to the canonical src/Lua.java (before other edits).
lua = rename_lines(lua, 2571, 2589, "arg", "requestArgs")     # case REQUEST
lua = rename_lines(lua, 3230, 3240, "target", "displayTarget")  # case DISPLAY
lua = rename_lines(lua, 3332, 3414, "target", "appendTarget")  # case APPEND
lua = rename_lines(lua, 3332, 3414, "type", "fieldType")      # case APPEND
lua = rename_lines(lua, 3415, 3425, "target", "cmdTarget")    # case ADDCMD
lua = rename_lines(lua, 3499, 3516, "target", "gaugeTarget")  # case SETGAUGE

# case KERNEL: rename inner locals first, then the case-level locals.
lua = rename_block(lua, 3754, "target", "signalPid")
lua = rename_block(lua, 3775, "pid", "nicePid")
lua = rename_block(lua, 3818, "pid", "procPid")
lua = rename_lines(lua, 3845, 3846, "arg", "serveArgs")
lua = rename_lines(lua, 3744, 3887, "payload", "kernelPayload")
lua = rename_lines(lua, 3744, 3887, "arg", "kernelArg")
lua = rename_lines(lua, 3744, 3887, "scope", "kernelScope")
lua = rename_lines(lua, 3744, 3887, "pid", "kernelPid")

# exec(Vector args): the parameter and the later String[] local share the name.
# Rename the parameter separately; do NOT rename body uses of `args` to `argv`,
# because LuaFunction has a `private Vector argv` field that would silently
# shadow the intended local and throw an NPE when os.execute runs.
lua = rename_lines(lua, 4426, 4431, "args", "callArgs")       # exec(Vector) parameter
lua = rename_lines(lua, 4457, 4680, "args", "cmdArgs")        # String[] args local
lua = rename_block(lua, 4495, "in", "inputStream")            # exec(".", ...)

# Static helpers must live on the top-level class (CLDC/Java 1.4 forbids
# static members in inner classes). Move them out of Lua.LuaFunction.
type_decl = ('        public static String type(Object item) { return item == null || item == LUA_NIL ? "nil" : '
             'item instanceof String ? "string" : item instanceof Double ? "number" : item instanceof Boolean ? '
             '"boolean" : item instanceof LuaFunction ? "function" : item instanceof Hashtable ? '
             '(Lua.isScreenTable(item) ? "screen" : "table") : item instanceof InputStream || '
             'item instanceof OutputStream || item instanceof StringBuffer || item instanceof StringItem ? '
             '"stream" : item instanceof SocketConnection || item instanceof StreamConnection ? "connection" : '
             'item instanceof ServerSocketConnection ? "server" : item instanceof Displayable || '
             'item instanceof Canvas ? "screen" : item instanceof Image ? "image" : item instanceof Command ? '
             '"button" : item instanceof Player ? "audio" : "userdata"; }\n')
lua = replace(lua, type_decl, "")

list_start = lua.index("        public static boolean isListTable(Hashtable table) {\n")
list_end = lua.index("        private int getFieldNumber(Hashtable table, String key, int fallback)",
                     list_start)
helpers = lua[list_start:list_end]
lua = lua[:list_start] + lua[list_end:]
helpers = helpers.replace("(Lua.isScreenTable(item) ?", "(isScreenTable(item) ?")

anchor = "    private Hashtable getMetatable(Object obj) {\n"
lua = replace(lua, anchor,
    "    // CLDC-safe static helpers (shared with inner class LuaFunction).\n"
    + '    public static String type(Object item) { return '
    + 'item == null || item == LUA_NIL ? "nil" : '
    + 'item instanceof String ? "string" : '
    + 'item instanceof Double ? "number" : '
    + 'item instanceof Boolean ? "boolean" : '
    + 'item instanceof LuaFunction ? "function" : '
    + 'item instanceof Hashtable ? (isScreenTable(item) ? "screen" : "table") : '
    + 'item instanceof InputStream || item instanceof OutputStream || item instanceof StringBuffer || '
    + 'item instanceof StringItem ? "stream" : '
    + 'item instanceof SocketConnection || item instanceof StreamConnection ? "connection" : '
    + 'item instanceof ServerSocketConnection ? "server" : '
    + 'item instanceof Displayable || item instanceof Canvas ? "screen" : '
    + 'item instanceof Image ? "image" : '
    + 'item instanceof Command ? "button" : '
    + 'item instanceof Player ? "audio" : "userdata"; }\n'
    + helpers + "\n" + anchor)

# Qualified references to the moved helpers.
lua = lua.replace("LuaFunction.type(", "Lua.type(")
lua = lua.replace("LuaFunction.toVector(", "Lua.toVector(")

# Classic explicit boxing / unboxing (no autoboxing at -source 1.4).
replacements = [
    ('        ITEM.put("status", status);',
     '        ITEM.put("status", new Integer(status));'),
    ('catch (Exception e) { return e instanceof SecurityException ? 13 : 1; }',
     'catch (Exception e) { return new Double(e instanceof SecurityException ? 13 : 1); }'),
    ('result.addElement(MOD == PEER ? conn.getPort() : conn.getLocalPort());',
     'result.addElement(new Integer(MOD == PEER ? conn.getPort() : conn.getLocalPort()));'),
    ('case VIBRATE: midlet.display.vibrate(args.isEmpty() ? new Integer(500) : '
     'args.elementAt(0) instanceof Double ? new Integer(((Double) args.elementAt(0)).intValue()) : '
     '(Integer) gotbad(1, "vibrate", "number expected")); break;',
     'case VIBRATE: midlet.display.vibrate(args.isEmpty() ? 500 : '
     'args.elementAt(0) instanceof Double ? ((Double) args.elementAt(0)).intValue() : '
     '((Integer) gotbad(1, "vibrate", "number expected")).intValue()); break;'),
    ('new Double(new Double(conn.getResponseCode()))',
     'new Double(conn.getResponseCode())', 2),
    ('public int getNumber(String s, int fallback) { try { return Integer.valueOf(s); }',
     'public int getNumber(String s, int fallback) { try { return Integer.parseInt(s); }'),
    ('payload.addElement(builtin);', 'payload.addElement(new Boolean(builtin));'),
    ('payload.addElement(true);', 'payload.addElement(new Boolean(true));'),
    ('            int owner = (args.size() < 3) ? new Integer(id) : '
     '((args.elementAt(2) instanceof Boolean) ? new Integer((Boolean) args.elementAt(2) ? id : 1000) : '
     '(Integer) gotbad(3, "popen", "boolean expected, got " + type(args.elementAt(2))));',
     '            int owner = id;\n'
     '            if (args.size() >= 3) {\n'
     '                if (args.elementAt(2) instanceof Boolean) { '
     'owner = ((Boolean) args.elementAt(2)).booleanValue() ? id : 1000; }\n'
     '                else { return (Vector) gotbad(3, "popen", "boolean expected, got " + '
     'type(args.elementAt(2))); }\n'
     '            }'),
    ('result.addElement(((Double) digest.get("status")).intValue());',
     'result.addElement(new Integer(((Double) digest.get("status")).intValue()));'),
    ('                        result.addElement(1);',
     '                        result.addElement(new Integer(1));'),
]
for item in replacements:
    if isinstance(item, tuple):
        lua = replace(lua, *item)
    else:
        lua = replace(lua, item, item)

lua, n = re.subn(r'status = \(Integer\) (popen\([^\n]*?\.elementAt\(0\));',
                 r'status = ((Integer) \1).intValue();', lua)
assert n == 2, "expected 2 popen unboxings, found %d" % n

write("Lua.java", lua)
