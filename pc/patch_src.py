#!/usr/bin/env python3
"""Build-time patches applied to a work copy of src/ so it compiles with a
modern javac on the desktop. Nothing in src/ itself is modified.

src/ is already CLDC/Java 1.4-compatible (it builds with both sdkcli.jar and
JDK 8 javac), so the only remaining desktop-specific adjustments are:
  1. add a single-type import for lcdui.List, which wins over the wildcard
     java.util.* / lcdui.* imports;
  2. wrap every case body of every switch in braces (harmless with the current
     unique case-local names);
  3. desktop runtime fixes: reset Lua's token cursor on run(), optional exec
     tracing, avoid the "/bin/." directory shadow, and an AWT-backed PNG
     export in LuaCanvas.saveImage().
"""
import re
import sys

SRC = sys.argv[1]


def patch_file(path, ops):
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    for find, repl, name in ops:
        assert find in text, "%s: pattern not found: %s" % (path, name)
        text = text.replace(find, repl, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def add_list_import(path):
    patch_file(path, [(
        "import javax.microedition.lcdui.*;",
        "import javax.microedition.lcdui.List;\nimport javax.microedition.lcdui.*;",
        "list-import",
    )])


LABEL_RUN = re.compile(r"^(\s*)((?:(?:case\s+.*?|default)\s*:)(?:\s+(?:case\s+.*?|default)\s*:)*)(.*)$")


def wrap_all_switch_cases(path):
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    out = []
    i = 0
    n = len(text)
    while i < n:
        sw = text.find("switch (", i)
        if sw < 0:
            out.append(text[i:])
            break
        br = text.find("{", sw)
        if br < 0 or br - sw > 500:
            out.append(text[i:br if br >= 0 else n])
            i = br if br >= 0 else n
            continue
        out.append(text[i:br + 1])
        depth = 1
        j = br + 1
        end = None
        while j < n:
            c = text[j]
            if c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    end = j
                    break
            j += 1
        if end is None:
            out.append(text[br + 1:])
            break
        body = text[br + 1:end]
        lines = body.split("\n")
        wrapped = []
        open_block = False
        prev_was_label = False
        for raw in lines:
            m = LABEL_RUN.match(raw)
            if m:
                indent = m.group(1)
                labels = m.group(2)
                rest = m.group(3).strip()
                if open_block and not prev_was_label:
                    wrapped.append("}")
                if rest:
                    wrapped.append("%s%s { %s }" % (indent, labels, rest))
                    open_block = False
                else:
                    wrapped.append("%s%s {" % (indent, labels))
                    open_block = True
                prev_was_label = True
            else:
                wrapped.append(raw)
                prev_was_label = False
        if open_block:
            wrapped.append("}")
        out.append("\n".join(wrapped))
        out.append("}")
        i = end + 1
    with open(path, "w", encoding="utf-8") as f:
        f.write("".join(out))


def fix_canvas_save(path):
    # MIDP cannot read the pixels of an Image, so src/LuaCanvas.saveImage() is
    # a -1 stub on the device. The desktop shim can, so swap in an AWT-backed
    # PNG export (used by the paint app's Save command).
    patch_file(path, [(
        "    public int saveImage(String path, Hashtable scope) { return -1; }",
        "    public int saveImage(String path, Hashtable scope) {\n"
        "        try {\n"
        "            ensureBuffer();\n"
        "            java.awt.image.BufferedImage img = new java.awt.image.BufferedImage(bufferWidth, bufferHeight, java.awt.image.BufferedImage.TYPE_INT_ARGB);\n"
        "            java.awt.Graphics2D g2 = img.createGraphics();\n"
        "            g2.drawImage(buffer.awt(), 0, 0, null);\n"
        "            g2.dispose();\n"
        "            java.io.ByteArrayOutputStream baos = new java.io.ByteArrayOutputStream();\n"
        "            javax.imageio.ImageIO.write(img, \"png\", baos);\n"
        "            return midlet.write(path, baos.toByteArray(), 0, scope);\n"
        "        } catch (Exception e) { return -1; }\n"
        "    }",
        "canvas-save-image",
    )])


def fix_token_index(path):
    # Lua.run() reuses the instance cursor without resetting it, so a second
    # run() on the same Lua (e.g. /bin/lua loading a chunk and the caller
    # re-running it) starts at EOF and skips every statement. Reset it before
    # the statement loop.
    patch_file(path, [(
        "frameStack.removeAllElements();\n        clearThrown();\n        silent = false;",
        "frameStack.removeAllElements();\n        clearThrown();\n        tokenIndex = 0;\n        silent = false;",
        "run-token-index-reset",
    )])


def fix_exec_debug(path):
    # Optional exec tracing (opentty.execdbg=1) for the desktop runner.
    patch_file(path, [(
        "String mainCommand = midlet.getCommand(command), argument = midlet.getArgument(command);\n"
        "                String[] cmdArgs = midlet.splitArgs(argument);",
        "String mainCommand = midlet.getCommand(command), argument = midlet.getArgument(command);\n"
        "                String[] cmdArgs = midlet.splitArgs(argument);\n"
        "                if ((System.getProperty(\"opentty.execdbg\") != null)) { System.out.println(\"[execdbg] main=\" + mainCommand + \" args=\" + java.util.Arrays.toString(cmdArgs)); }",
        "exec-debug",
    )])


def fix_exec_dot_shadow(path):
    # On the desktop, "/bin/." resolves as the bin *directory* (an empty
    # stream), so the "/bin/<main>" branch swallows a "." command before the
    # source-branch below can run the file. Keep "." out of that branch.
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    old = "else if ((in = open(\"/bin/\" + mainCommand, father)) != null) { status = ((Integer) popen(\"/bin/\" + mainCommand, midlet.genpid(), argument, id, output, father, in).elementAt(0)).intValue(); }"
    new = "else if (!mainCommand.equals(\".\") && (program = midlet.joinpath(\"/bin/\" + mainCommand, father)) != null && midlet.canExecute(program, id) && (in = open(\"/bin/\" + mainCommand, father)) != null) {"
    if new in text or "!mainCommand.equals(\".\") && (in = open(\"/bin/\" + mainCommand, father)) != null" in text:
        return
    assert old in text, "%s: pattern not found: exec-dot-shadow" % path
    with open(path, "w", encoding="utf-8") as f:
        f.write(text.replace(old, new, 1))


open_ = SRC + "/OpenTTY.java"
lua_ = SRC + "/Lua.java"

add_list_import(open_)
add_list_import(lua_)
wrap_all_switch_cases(lua_)
fix_token_index(lua_)
fix_exec_debug(lua_)
fix_exec_dot_shadow(lua_)
fix_canvas_save(SRC + "/LuaCanvas.java")
print("patched", open_, "and", lua_)
