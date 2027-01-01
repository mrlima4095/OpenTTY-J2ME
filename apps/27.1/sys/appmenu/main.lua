#!/bin/lua

-- App menu / launcher init for OpenTTY.
-- Performs the normal init bootstrap, then shows an application list instead of
-- starting xterm directly. Desktop entries live in /home/.desktop.

local function setdefault(k, v)
    if os.getenv(k) == nil then os.setenv(k, v) end
end

setdefault("PATCH", "RISC-V Revival")
setdefault("VERSION", getAppProperty("MIDlet-Version") or "27.1")
setdefault("RELEASE", "beta")
setdefault("SHELL", "/bin/sh")
setdefault("PATH", "/bin")

for k, v in pairs({ ["TYPE"] = "platform", ["CONFIG"] = "configuration", ["PROFILE"] = "profiles", ["LOCALE"] = "locale" }) do
    local cur = os.getenv(k)
    if cur == nil or cur == "" then
        local ok, val = pcall(getAppProperty, "/microedition." .. v)
        if ok and val ~= nil then os.setenv(k, val) end
    end
end

if arg and arg[1] then
    if string.startswith(arg[1], "--serve=") then
        local program = string.sub(arg[1], string.len("--serve="))
        if program == "" or not program then
            print("/bin/appmenu: missing executable")
            os.exit(1)
        end
        pcall(os.request, 1, "serve", os.join(program))
    else
        print("appmenu: " .. tostring(arg[1]) .. ": not found")
    end
end

pcall(io.mount, io.read("/etc/fstab"))

pcall(os.request, "1", "setsh", require("/bin/sh"))

if io.read("/etc/profile") ~= "" then
    pcall(io.popen, "/etc/profile")
end

local DESKTOP = "/home/.desktop"
local scope = os.scope and os.scope() or { PWD = "/home/", USER = (java and java.midlet and java.midlet.username) or "user" }
if type(scope) ~= "table" then scope = { PWD = "/home/", USER = "user" } end
if not scope["PWD"] then scope["PWD"] = "/home/" end
if not scope["USER"] then scope["USER"] = (java and java.midlet and java.midlet.username) or "user" end

pcall(os.setproc, "name", "appmenu")

local appmenu = graphics.new("list", "OpenTTY " .. (os.getenv("VERSION") or ""))
local cmdLaunch = graphics.new("command", { label = "Launch", type = "ok", priority = 1 })
local cmdRun = graphics.new("command", { label = "Run", type = "screen", priority = 2 })
local cmdTerminal = graphics.new("command", { label = "Terminal", type = "screen", priority = 3 })
local cmdRefresh = graphics.new("command", { label = "Refresh", type = "screen", priority = 4 })
local cmdConfig = graphics.new("command", { label = "Config", type = "screen", priority = 5 })
local cmdSwitch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 6 })
local cmdExit = graphics.new("command", { label = "Exit", type = "exit", priority = 7 })

local entries = {}

local function trim(s)
    if s == nil then return "" end
    s = tostring(s)
    return string.trim and string.trim(s) or (string.match(s, "^%s*(.-)%s*$") or s)
end

local function splitLine(line)
    -- Prefer '|' delimiter; fall back to comma for legacy entries.
    local sep = string.find(line, "|", 1, true) and "|" or ","
    local out = {}
    local i = 1
    while true do
        local j = string.find(line, sep, i, true)
        if not j then
            out[#out + 1] = string.sub(line, i)
            break
        end
        out[#out + 1] = string.sub(line, i, j - 1)
        i = j + 1
        if #out == 3 then
            out[#out + 1] = string.sub(line, i) -- rest = icon/extra
            break
        end
    end
    return out
end

local function ensureDesktop()
    local content = io.read(DESKTOP)
    if not content or content == "" then
        content = table.concat({
            "Terminal|/bin/xterm||",
            "Lua Shell|/bin/lua||",
            "Clock|/bin/clock||",
            "Htop|/bin/htop||",
            "Lock|/bin/lock||",
            ""
        }, "\n")
        pcall(io.write, content, DESKTOP)
    end
    return content
end

local function readDesktop()
    return ensureDesktop()
end

local function splitLines(content)
    local out = {}
    local s = tostring(content or "")
    local i = 1
    while true do
        local j = string.find(s, "\n", i, true)
        if not j then
            local last = string.sub(s, i)
            if last ~= "" then out[#out + 1] = last end
            break
        end
        out[#out + 1] = string.sub(s, i, j - 1)
        i = j + 1
    end
    return out
end

local function parseDesktop(content)
    local list = {}
    local lines = splitLines(content)
    for i = 1, #lines do
        local line = trim(lines[i])
        if line ~= "" and not string.startswith(line, "#") then
            local parts = splitLine(line)
            local name = trim(parts[1] or "")
            local app = trim(parts[2] or "")
            local args = tostring(parts[3] or "")
            local icon = trim(parts[4] or "")
            if name ~= "" and app ~= "" then
                list[#list + 1] = { name = name, app = app, args = args, icon = icon }
            end
        end
    end
    if #list == 0 then
        list[#list + 1] = { name = "Terminal", app = "/bin/xterm", args = "", icon = "" }
    end
    return list
end

local function saveDesktop(list)
    local out = {}
    for i = 1, #list do
        local e = list[i]
        out[#out + 1] = tostring(e.name or "") .. "|" .. tostring(e.app or "") .. "|" .. tostring(e.args or "") .. "|" .. tostring(e.icon or "")
    end
    pcall(io.write, table.concat(out, "\n") .. "\n", DESKTOP)
end

local function loadIcon(path)
    if not path or path == "" then return nil end
    local ok, img = pcall(graphics.render, path)
    if ok and img then return img end
    return nil
end

local function alert(title, msg)
    pcall(graphics.display, graphics.new("alert", tostring(title), tostring(msg)))
end

local function loadApps()
    pcall(graphics.clear, appmenu)
    entries = parseDesktop(readDesktop())
    for i = 1, #entries do
        local e = entries[i]
        local icon = loadIcon(e.icon)
        if icon then
            pcall(graphics.append, appmenu, e.name, icon)
        else
            pcall(graphics.append, appmenu, e.name)
        end
    end
end

local function findEntry(name)
    if not name or name == "" then return nil end
    for i = 1, #entries do
        if entries[i].name == name then return entries[i], i end
    end
    return nil
end

local function runCommandLine(cmdline)
    cmdline = trim(cmdline)
    if cmdline == "" then return end
    local function task()
        local ok, res = pcall(os.execute, cmdline)
        if not ok then
            pcall(alert, "Run", "Error: " .. tostring(res))
        end
    end
    local ok = pcall(java.run, task, "MIDlet-Run")
    if not ok then
        local ok2, err = pcall(os.execute, cmdline)
        if not ok2 then pcall(alert, "Run", "Error: " .. tostring(err)) end
    end
end

local function launchEntry(entry)
    if not entry then return end
    local cmd = tostring(entry.app or "")
    local a = tostring(entry.args or "")
    if cmd == "" then return end
    local cmdline = cmd
    if a ~= "" then cmdline = cmd .. " " .. a end

    -- Screen/interactive apps are started in background so the menu stays responsive.
    local function task()
        local ok, err = pcall(os.execute, cmdline)
        if not ok then
            pcall(alert, "Launch", "Failed: " .. tostring(err))
        end
    end
    local ok = pcall(java.run, task, "MIDlet-App")
    if not ok then
        local ok2, err = pcall(os.execute, cmdline)
        if not ok2 then pcall(alert, "Launch", "Failed: " .. tostring(err)) end
    end
end

local function openTerminal()
    runCommandLine("/bin/xterm")
end

local function promptText(title, label, value, cb)
    local form = graphics.new("screen", title)
    local field = graphics.new("field", { label = label, value = value or "", length = 256, mode = "any" })
    local ok = graphics.new("command", { label = "OK", type = "ok", priority = 1 })
    local cancel = graphics.new("command", { label = "Cancel", type = "back", priority = 2 })
    graphics.append(form, field)
    graphics.addCommand(form, ok)
    graphics.addCommand(form, cancel)
    graphics.handler(form, {
        [ok] = function(v)
            if v == nil or v == "" then v = graphics.GetText(field) end
            cb(true, tostring(v or ""))
        end,
        [cancel] = function() cb(false, nil) end
    })
    graphics.display(form)
end

local function showRun()
    promptText("Run", "Command", "", function(ok, value)
        if not ok then graphics.display(appmenu) return end
        value = trim(value)
        if value == "" then graphics.display(appmenu) return end
        graphics.display(appmenu)
        runCommandLine(value)
    end)
end

local function addApp()
    promptText("Add app", "Name", "", function(ok, name)
        if not ok then graphics.display(appmenu) return end
        name = trim(name)
        if name == "" then graphics.display(appmenu) return end
        promptText("Add app", "Command (/path or cmd)", "", function(ok2, app)
            if not ok2 then graphics.display(appmenu) return end
            app = trim(app)
            if app == "" then graphics.display(appmenu) return end
            promptText("Add app", "Args (optional)", "", function(ok3, args)
                if not ok3 then graphics.display(appmenu) return end
                promptText("Add app", "Icon path (optional)", "", function(ok4, icon)
                    if not ok4 then graphics.display(appmenu) return end
                    entries[#entries + 1] = { name = name, app = app, args = tostring(args or ""), icon = trim(icon) }
                    saveDesktop(entries)
                    loadApps()
                    graphics.display(appmenu)
                end)
            end)
        end)
    end)
end

local function deleteApp()
    local name = nil
    -- try to read selection by asking user to type? easier: show a list of names
    local list = graphics.new("list", "Remove app")
    local del = graphics.new("command", { label = "Remove", type = "ok", priority = 1 })
    local back = graphics.new("command", { label = "Back", type = "back", priority = 2 })
    for i = 1, #entries do graphics.append(list, entries[i].name) end
    graphics.addCommand(list, del)
    graphics.addCommand(list, back)
    local function doDel(selected)
        if selected and selected ~= "" then
            local _, idx = findEntry(tostring(selected))
            if idx then table.remove(entries, idx) end
            saveDesktop(entries)
            loadApps()
        end
        graphics.display(appmenu)
    end
    graphics.handler(list, { [del] = doDel, [graphics.fire] = doDel, [back] = function() graphics.display(appmenu) end })
    graphics.display(list)
end

local function showConfig()
    local menu = graphics.new("list", "App Menu Config")
    local pick = graphics.new("command", { label = "Select", type = "ok", priority = 1 })
    local back = graphics.new("command", { label = "Back", type = "back", priority = 2 })
    local items = { "Add app", "Remove app", "Open .desktop", "Reload", "About" }
    for i = 1, #items do graphics.append(menu, items[i]) end
    graphics.addCommand(menu, pick)
    graphics.addCommand(menu, back)
    local function act(selected)
        selected = tostring(selected or "")
        if selected == "Add app" then addApp()
        elseif selected == "Remove app" then deleteApp()
        elseif selected == "Open .desktop" then
            local content = io.read(DESKTOP) or ""
            local form = graphics.new("screen", ".desktop")
            local tf = graphics.new("field", { label = "Entries", value = content, length = 4096, mode = "any" })
            local save = graphics.new("command", { label = "Save", type = "ok", priority = 1 })
            local cancel = graphics.new("command", { label = "Cancel", type = "back", priority = 2 })
            graphics.append(form, tf)
            graphics.addCommand(form, save)
            graphics.addCommand(form, cancel)
            graphics.handler(form, {
                [save] = function(v)
                    if v == nil or v == "" then v = graphics.GetText(tf) end
                    pcall(io.write, tostring(v or ""), DESKTOP)
                    loadApps()
                    graphics.display(appmenu)
                end,
                [cancel] = function() graphics.display(appmenu) end
            })
            graphics.display(form)
        elseif selected == "Reload" then loadApps(); graphics.display(appmenu)
        elseif selected == "About" then
            alert("App Menu", "OpenTTY App Menu\nDesktop file: /home/.desktop\nFormat: name|command|args|icon")
            graphics.display(appmenu)
        else
            graphics.display(appmenu)
        end
    end
    graphics.handler(menu, { [pick] = act, [graphics.fire] = act, [back] = function() graphics.display(appmenu) end })
    graphics.display(menu)
end

local function selectedEntry(name)
    local e = findEntry(tostring(name or ""))
    return e
end

graphics.addCommand(appmenu, cmdLaunch)
graphics.addCommand(appmenu, cmdRun)
graphics.addCommand(appmenu, cmdTerminal)
graphics.addCommand(appmenu, cmdRefresh)
graphics.addCommand(appmenu, cmdConfig)
graphics.addCommand(appmenu, cmdSwitch)
graphics.addCommand(appmenu, cmdExit)

graphics.handler(appmenu, {
    [cmdLaunch] = function(sel) local e = selectedEntry(sel); if e then launchEntry(e) else alert("App Menu", "Select an app first.") end end,
    [graphics.fire] = function(sel) local e = selectedEntry(sel); if e then launchEntry(e) end end,
    [cmdRun] = function() showRun() end,
    [cmdTerminal] = function() openTerminal() end,
    [cmdRefresh] = function() loadApps() end,
    [cmdConfig] = function() showConfig() end,
    [cmdSwitch] = graphics.taskmngr,
    [cmdExit] = function() os.exit() end
})

loadApps()
os.setproc("screen", appmenu)
graphics.display(appmenu)
pcall(os.su, (java and java.midlet and java.midlet.username) or "user")
pcall(os.scope, scope)
