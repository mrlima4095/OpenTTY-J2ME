#!/usr/bin/env python3
"""Strip the graphics.canvas API from a work copy of src/ for --lite builds.

Nothing in src/ itself is modified. The lite build compiles without
LuaCanvas.java; graphics.canvas is not registered, so Lua sees nil there.
Calls to the CANVAS / CANVAS_ASSIGN natives report an explicit error.

Usage: res/patch_lite.py <lite-src-dir>
"""
import os
import sys

WORK = sys.argv[1]
LUA = os.path.join(WORK, "Lua.java")
CANVAS = os.path.join(WORK, "LuaCanvas.java")

with open(LUA, "r", encoding="utf-8") as f:
    text = f.read()


def cut(start, end, name, keep_end=False):
    global text
    i = text.find(start)
    assert i >= 0, "pattern not found: %s start" % name
    j = text.find(end, i + len(start))
    assert j >= 0, "pattern not found: %s end" % name
    text = text[:i] + (text[j:] if keep_end else text[j + len(end):])


# 1. Remove the graphics.canvas package registration (leaves graphics.canvas nil).
cut("        // Package [graphics.canvas] - free-form drawing surface (see LuaCanvas).\n",
    "        graphics.put(\"canvas\", canvas);\n",
    "canvas registration")

# 2. Replace the canvas native dispatch with a clear lite-build error.
dispatch = ("                case CANVAS: return canvasApi(nativeName, args);\n"
            "                case CANVAS_ASSIGN: return canvasAssign(args);\n")
assert dispatch in text, "pattern not found: canvas dispatch"
text = text.replace(dispatch,
                    "                case CANVAS: case CANVAS_ASSIGN: return gotbad(1, \"graphics.canvas\", \"not available in lite build\");\n", 1)

# 3. Remove the entire API 004 (LuaCanvas) implementation block.
cut("        // |\n"
    "        // | " + "-=" * 10 + "-\n"
    "        // | API 004 - Lua Canvas [graphics.canvas]\n",
    "        // |\n"
    "        private Object exec(String code, Hashtable scope) throws Exception",
    "canvas API", keep_end=True)

assert "LuaCanvas" not in text, "Lua.java still references LuaCanvas after the lite patch"
with open(LUA, "w", encoding="utf-8") as f:
    f.write(text)

if os.path.exists(CANVAS):
    os.remove(CANVAS)
print("patch_lite: Lua.java stripped of graphics.canvas; LuaCanvas.java removed")
