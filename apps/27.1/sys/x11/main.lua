#!/bin/lua

local version = "0.8"
local release_date = "2026-09-01"

local legacy = require("legacy")

os.setproc("name", "x11")
os.setproc("version", version)

local function warn(key)
    local time = string.split(os.date())
    local log = io.read("/tmp/logs")
    io.write(string.trim((log or "") .. "\n[WARN] " .. time[4] .. " An error occurred, '" .. tostring(key) .. "' not found"), "/tmp/logs", "a")
end

local function num(value, fallback)
    if value and value ~= "" then
        local ok, n = pcall(tonumber, string.trim(value))
        if ok and n then return n end
    end
    return fallback
end

local function xterm()
    local prev = graphics.db["xterm"]
    if prev then graphics.display(prev) end
end

local function runCommand(cmd)
    return legacy.run(cmd)
end

-- Load legacy INI screen content: `-e <text>`, a /java/... or RMS path, or raw
-- inline INI text (the old `xserver` passed getcontent(argument) directly).
local function source(target, parts, start)
    if target == nil then
        print("x11: missing file")
        return nil
    end
    if target == "-e" then
        local inline_parts = {}
        for i = start or 2, #(parts or {}) do
            inline_parts[#inline_parts + 1] = tostring(parts[i])
        end
        local inline = table.concat(inline_parts, " ")
        if inline == "" then
            print("x11: missing inline content after -e")
            return nil
        end
        return legacy.decode(inline)
    end
    local path = legacy.path(target)
    if legacy.file_exists(path) then
        return legacy.source(target)
    end
    if string.find(target, "=", 1, true) then
        return legacy.decode(target)
    end
    print("x11: " .. target .. ": not found")
    return nil
end

local function buildScreen(conf)
    if not conf then return end
    local screen = graphics.new("screen", conf["screen.title"] or "OpenTTY")

    if conf["screen.content"] then
        graphics.append(screen, { type = "text", label = "", value = conf["screen.content"] })
    end

    if conf["screen.fields"] then
        local ids = string.split(conf["screen.fields"], ",")
        for i = 1, #ids do
            local id = string.trim(ids[i])
            if id ~= "" then
                local ftype = string.lower(string.trim(conf[id .. ".type"] or "text"))
                if ftype == "image" then
                    if conf[id .. ".img"] then
                        graphics.append(screen, { type = "image", img = conf[id .. ".img"] })
                    end
                elseif ftype == "text" then
                    graphics.append(screen, { type = "text", label = conf[id .. ".label"] or "", value = conf[id .. ".value"] or "", style = conf[id .. ".style"] or "default" })
                elseif ftype == "item" then
                    local cmd = conf[id .. ".cmd"]
                    graphics.append(screen, { type = "item", label = conf[id .. ".label"] or cmd or "(button)", style = conf[id .. ".style"] or "default", root = function () if cmd then runCommand(cmd) else warn(id) end end })
                elseif ftype == "field" then
                    graphics.append(screen, { type = "field", label = conf[id .. ".label"] or "", value = conf[id .. ".value"] or "", mode = conf[id .. ".mode"] or "any" })
                elseif ftype == "choice" then
                    local opts = {}
                    if conf[id .. ".options"] then
                        local parts = string.split(conf[id .. ".options"], ",")
                        for j = 1, #parts do opts[j] = string.trim(parts[j]) end
                    end
                    graphics.append(screen, { type = "choice", label = conf[id .. ".label"] or "", mode = conf[id .. ".mode"] or "exclusive", options = opts, root = function () end })
                elseif ftype == "gauge" then
                    graphics.append(screen, { type = "gauge", label = conf[id .. ".label"] or "", interactive = true, maxValue = num(conf[id .. ".max"], 100), value = num(conf[id .. ".value"], 0) })
                elseif ftype == "spacer" then
                    graphics.append(screen, { type = "spacer", width = num(conf[id .. ".w"], 1), height = num(conf[id .. ".h"], 10) })
                end
            end
        end
    end

    local back = graphics.new("command", { label = conf["screen.back.label"] or "Back", type = "back", priority = 1 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })
    graphics.addCommand(screen, back)
    graphics.addCommand(screen, switch)
    local handlers = {
        [back] = function ()
            if conf["screen.back"] then runCommand(conf["screen.back"]) end
            xterm()
            os.exit(0)
        end,
        [switch] = graphics.taskmngr
    }

    if conf["screen.button"] then
        local menu = graphics.new("command", { label = conf["screen.button"], type = "ok", priority = 2 })
        graphics.addCommand(screen, menu)
        handlers[menu] = function ()
            if conf["screen.button.cmd"] then runCommand(conf["screen.button.cmd"]) end
            xterm()
            os.exit(0)
        end
    end

    graphics.handler(screen, handlers)
    os.setproc("screen", screen)
    graphics.display(screen)
end

local function buildList(conf)
    if not conf then return end
    local list = graphics.new("list", conf["list.title"] or "OpenTTY")
    local icon
    if conf["list.icon"] then
        local ok, img = pcall(graphics.render, os.join(conf["list.icon"]))
        if ok and img then icon = img end
    end

    if conf["list.content"] then
        local items = string.split(conf["list.content"], ",")
        for i = 1, #items do
            local v = string.trim(items[i])
            if v ~= "" then
                if icon then graphics.append(list, v, icon) else graphics.append(list, v) end
            end
        end
    end

    if conf["list.source"] then
        local src = io.read(legacy.path(conf["list.source"]))
        if src and string.trim(src) ~= "" then
            local lines = string.split(legacy.expand(src), "\n")
            for i = 1, #lines do
                local line = string.trim(lines[i])
                if line ~= "" then
                    local eq = string.find(line, "=")
                    local name, cmd
                    if eq then
                        name = string.trim(string.sub(line, 1, eq - 1))
                        cmd = string.trim(string.sub(line, eq + 1))
                    else
                        name = line
                        cmd = "true"
                    end
                    if icon then graphics.append(list, name, icon) else graphics.append(list, name) end
                    conf[name] = cmd
                end
            end
        end
    end

    local back = graphics.new("command", { label = conf["list.back.label"] or "Back", type = "back", priority = 1 })
    local go = graphics.new("command", { label = conf["list.button"] or "Select", type = "ok", priority = 2 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })

    local function run(selected)
        if selected then
            local cmd = conf[selected]
            if cmd then
                xterm()
                runCommand(cmd)
            else
                warn(selected)
                runCommand("log add warn An error occurred, '" .. selected .. "' not found")
            end
        end
        os.exit(0)
    end

    graphics.addCommand(list, back)
    graphics.addCommand(list, go)
    graphics.addCommand(list, switch)
    graphics.handler(list, {
        [back] = function ()
            if conf["list.back"] then runCommand(conf["list.back"]) end
            xterm()
            os.exit(0)
        end,
        [go] = run, [graphics.fire] = run,
        [switch] = graphics.taskmngr
    })
    os.setproc("screen", list)
    graphics.display(list)
end

local function buildQuest(conf)
    if not conf then return end
    if not (conf["quest.label"] and conf["quest.key"] and conf["quest.cmd"]) then
        print("x11: quest: malformed quest.conf settings")
        return
    end
    local form = graphics.new("screen", conf["quest.title"] or "OpenTTY")
    graphics.append(form, { type = "field", label = conf["quest.label"], value = conf["quest.content"] or "", mode = conf["quest.type"] or "any" })
    local back = graphics.new("command", { label = conf["quest.back.label"] or "Cancel", type = "back", priority = 2 })
    local send = graphics.new("command", { label = conf["quest.cmd.label"] or "Send", type = "ok", priority = 1 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })

    local function done(value)
        if value and string.trim(value) ~= "" then
            legacy.setenv(conf["quest.key"], value)
            xterm()
            runCommand(conf["quest.cmd"])
        end
        os.exit(0)
    end

    graphics.addCommand(form, back)
    graphics.addCommand(form, send)
    graphics.addCommand(form, switch)
    graphics.handler(form, {
        [back] = function ()
            if conf["quest.back"] then runCommand(conf["quest.back"]) end
            xterm()
            os.exit(0)
        end,
        [send] = done,
        [switch] = graphics.taskmngr
    })
    os.setproc("screen", form)
    graphics.display(form)
end

local function buildEdit(conf)
    if not conf then return end
    if not (conf["edit.key"] and conf["edit.cmd"]) then
        print("x11: edit: malformed edit.conf settings")
        return
    end
    local content = conf["edit.content"] or ""
    if conf["edit.source"] then
        local src = io.read(legacy.path(conf["edit.source"]))
        if src then content = src end
    end
    local box = graphics.new("edit", conf["edit.title"] or "OpenTTY", content)
    local back = graphics.new("command", { label = conf["edit.back.label"] or "Back", type = "back", priority = 1 })
    local go = graphics.new("command", { label = conf["edit.cmd.label"] or "Run", type = "ok", priority = 2 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })

    local function save(text)
        if text and string.trim(text) ~= "" then
            legacy.setenv(conf["edit.key"], text)
            xterm()
            runCommand(conf["edit.cmd"])
        end
        os.exit(0)
    end

    graphics.addCommand(box, back)
    graphics.addCommand(box, go)
    graphics.addCommand(box, switch)
    graphics.handler(box, {
        [back] = function ()
            if conf["edit.back"] then runCommand(conf["edit.back"]) end
            xterm()
            os.exit(0)
        end,
        [go] = save,
        [switch] = graphics.taskmngr
    })
    os.setproc("screen", box)
    graphics.display(box)
end

local function buildItem(conf)
    if not conf then return end
    if not (conf["item.label"] and conf["item.cmd"]) then
        print("x11: item: malformed item.conf settings")
        return
    end
    local prev = graphics.db["xterm"]
    if prev then
        local cmd = conf["item.cmd"]
        graphics.append(prev, { type = "item", label = conf["item.label"], style = conf["item.style"] or "default", root = function () if cmd then runCommand(cmd) end end })
    end
end

local function gauge(text)
    local screen = graphics.new("screen", "Gauge")
    graphics.append(screen, { type = "gauge", label = text or "", interactive = false, maxValue = 100, value = 0 })
    local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })
    graphics.addCommand(screen, back)
    graphics.addCommand(screen, switch)
    graphics.handler(screen, { [back] = function () xterm() os.exit(0) end, [switch] = graphics.taskmngr })
    os.setproc("screen", screen)
    graphics.display(screen)
end

-- Basic legacy canvas screen ([ DISPLAY ] canvas.* keys from 1.14-1.16).
-- Renders the title and content lines on graphics.canvas and exposes the
-- legacy button/back commands as LCDUI commands.
local function buildCanvas(conf)
    if not conf then return end
    if graphics.canvas == nil then
        print("x11: canvas: not available in this build")
        return
    end
    local c = graphics.canvas.new({ title = conf["canvas.title"] or "OpenTTY" })
    c:clear()
    local y = 10
    if conf["canvas.content"] then
        local lines = string.split(conf["canvas.content"], "\n")
        for i = 1, #lines do
            c:text(lines[i], 10, y)
            y = y + 16
        end
    end

    c:command(conf["canvas.back.label"] or "Back", "back", 1, function()
        if conf["canvas.back"] then runCommand(conf["canvas.back"]) end
        xterm()
        os.exit(0)
    end)
    if conf["canvas.button"] then
        c:command(conf["canvas.button"], "screen", 2, function()
            if conf["canvas.button.cmd"] then runCommand(conf["canvas.button.cmd"]) end
            xterm()
            os.exit(0)
        end)
    end
    c:command("Switch to...", "screen", 2, function()
        graphics.taskmngr()
    end)
    os.setproc("screen", c)
    c:display()
end

local function banner()
    local previous = graphics.getCurrent()
    local screen = graphics.new("screen", "OpenTTY X.Org")
    local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })
    graphics.append(screen, "OpenTTY X.Org - X Server " .. version .. "\nRelease Date: " .. release_date .. "\nX Protocol Version 1, Revision 3\nBuild OS: " .. getAppProperty("/microedition.profiles"))
    graphics.addCommand(screen, back)
    graphics.addCommand(screen, switch)
    graphics.handler(screen, { [back] = function () local prev = graphics.db["xterm"] if prev then graphics.display(prev) else graphics.display(previous) end os.exit(0) end, [switch] = graphics.taskmngr })
    os.setproc("screen", screen)
    graphics.display(screen)
end

local function source_args(start)
    local parts = {}
    for i = start, #arg do
        parts[i] = arg[i] ~= nil and tostring(arg[i]) or ""
    end
    return source(parts[start], parts, start + 1)
end

local what = arg[1]
if what == "make" or what == "screen" then
    buildScreen(source_args(2))
elseif what == "list" then
    buildList(source_args(2))
elseif what == "quest" then
    buildQuest(source_args(2))
elseif what == "edit" then
    buildEdit(source_args(2))
elseif what == "item" then
    buildItem(source_args(2))
elseif what == "canvas" then
    buildCanvas(source_args(2))
elseif what == "version" then
    print("X Server " .. version)
elseif what == "title" then
    graphics.SetTitle(graphics.getCurrent(), arg[2])
elseif what == "tick" then
    graphics.SetTicker(graphics.getCurrent(), arg[2])
elseif what == "term" then
    xterm()
elseif what == "stop" then
    graphics.SetTitle(graphics.getCurrent(), "Terminal")
    xterm()
elseif what == "gauge" then
    gauge(arg[2])
elseif what == nil then
    banner()
else
    print(arg[0] .. ": " .. what .. ": not found")
end