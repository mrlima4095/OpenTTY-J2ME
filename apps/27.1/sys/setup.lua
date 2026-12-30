#!/bin/lua

os.setproc("name", "setup")

local previous = graphics.getCurrent()
local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 9 })
local exitCmd = graphics.new("command", { label = "Exit", type = "screen", priority = 8 })
local backCmd = graphics.new("command", { label = "Back", type = "back", priority = 2 })
local nextCmd = graphics.new("command", { label = "Next", type = "ok", priority = 1 })

local function alert(title, message)
    graphics.display(graphics.new("alert", title, message, { timeout = 4000 }))
end

local function start()
    local history = {}
    local current = nil
    local entries = {}

    local function finish()
        if previous then graphics.display(previous) end
        os.exit(0)
    end

    local function show(screen)
        current = screen
        os.setproc("screen", screen)
        graphics.display(screen)
    end

    local function forward(screen)
        table.insert(history, current)
        show(screen)
    end

    local function back()
        local target = table.remove(history)
        if target then show(target) else finish() end
    end

    local function parseEntries()
        entries = {}
        local cfg = io.read("/boot/grub.cfg") or ""
        if cfg == "" then
            table.insert(entries, { title = "OpenTTY", root = "/", init = "/bin/init" })
            return
        end

        local lines = string.split(cfg, "\n")
        local cur = nil
        for i = 1, #lines do
            local line = string.trim(lines[i])
            if line == "" or string.startswith(line, "#") or string.startswith(line, "set ") then
                -- ignored
            elseif string.startswith(line, "menuentry") then
                local q1 = string.find(line, "\"")
                local q2 = q1 and string.find(line, "\"", q1 + 1)
                local title = q1 and q2 and q2 > q1 and string.sub(line, q1 + 1, q2 - 1) or "OpenTTY"
                cur = { title = title, root = "/", init = "/bin/init" }
                table.insert(entries, cur)
            elseif cur and line == "}" then
                cur = nil
            elseif cur then
                local eq = string.find(line, "=")
                if eq then
                    local key = string.trim(string.sub(line, 1, eq - 1))
                    local val = string.trim(string.sub(line, eq + 1))
                    local q1 = string.find(val, "\"")
                    if q1 then
                        local q2 = string.find(val, "\"", q1 + 1)
                        if q2 then val = string.sub(val, q1 + 1, q2 - 1) end
                    end
                    if key == "root" then cur.root = val == "" and "/" or val
                    elseif key == "init" then cur.init = val == "" and "/bin/init" or val end
                end
            end
        end
    end

    local function writeEntries()
        local cfg = "set default=0"
        for i = 1, #entries do
            local e = entries[i]
            cfg = cfg .. "\n\nmenuentry \"" .. e.title .. "\" {\n    root=" .. e.root .. "\n    init=" .. e.init .. "\n}"
        end
        io.write(cfg, "/boot/grub.cfg")
    end

    local boot = graphics.new("list", "Config. OpenTTY", "implicit")
    local entry = graphics.new("screen", "Boot Entry")
    local editor = graphics.new("edit", "Boot Config", "", { length = 8192, mode = "any" })
    local credentials = graphics.new("screen", "Credentials")
    local hostname = graphics.new("edit", "Device Name", "localhost", { length = 32, mode = "any" })
    local mirrors = graphics.new("list", "Set mirrors", "implicit")
    local complete = graphics.new("screen", "Setup Complete")

    local bootNew = graphics.new("command", { label = "New", type = "screen", priority = 2 })
    local bootRemove = graphics.new("command", { label = "Remove", type = "screen", priority = 3 })
    local bootManual = graphics.new("command", { label = "Manual Edit", type = "screen", priority = 4 })
    graphics.addCommand(boot, nextCmd)
    graphics.addCommand(boot, bootNew)
    graphics.addCommand(boot, bootRemove)
    graphics.addCommand(boot, bootManual)
    graphics.addCommand(boot, exitCmd)
    graphics.addCommand(boot, switch)

    local entryAdd = graphics.new("command", { label = "Add", type = "ok", priority = 1 })
    local entryTitle = graphics.new("field", { label = "Title", value = "OpenTTY", length = 256, mode = "any" })
    local entryRoot = graphics.new("field", { label = "Root", value = "/", length = 256, mode = "any" })
    local entryInit = graphics.new("field", { label = "Init", value = "/bin/init", length = 256, mode = "any" })
    graphics.append(entry, ":: Create a boot entry for OpenTTY")
    graphics.append(entry, entryTitle)
    graphics.append(entry, entryRoot)
    graphics.append(entry, entryInit)
    graphics.addCommand(entry, entryAdd)
    graphics.addCommand(entry, backCmd)
    graphics.addCommand(entry, exitCmd)
    graphics.addCommand(entry, switch)

    local editorSave = graphics.new("command", { label = "Save", type = "ok", priority = 1 })
    graphics.addCommand(editor, editorSave)
    graphics.addCommand(editor, backCmd)
    graphics.addCommand(editor, exitCmd)
    graphics.addCommand(editor, switch)

    local currentUser = string.trim(io.read("/home/OpenRMS") or "")
    local userField = graphics.new("field", { label = "Username", value = currentUser, length = 256, mode = "any" })
    local oldPassField = graphics.new("field", { label = "Current Password", value = "", length = 256, mode = "password" })
    local newPassField = graphics.new("field", { label = "New Password", value = "", length = 256, mode = "password" })
    graphics.append(credentials, ":: Configure your account")
    graphics.append(credentials, userField)
    graphics.append(credentials, oldPassField)
    graphics.append(credentials, newPassField)
    graphics.addCommand(credentials, nextCmd)
    graphics.addCommand(credentials, backCmd)
    graphics.addCommand(credentials, exitCmd)
    graphics.addCommand(credentials, switch)

    graphics.addCommand(hostname, nextCmd)
    graphics.addCommand(hostname, backCmd)
    graphics.addCommand(hostname, exitCmd)
    graphics.addCommand(hostname, switch)

    graphics.append(mirrors, "opentty.fun [default]")
    graphics.append(mirrors, "github.com [direct - requires TLS support]")
    local mirrorSelect = graphics.new("command", { label = "Select", type = "ok", priority = 1 })
    graphics.addCommand(mirrors, mirrorSelect)
    graphics.addCommand(mirrors, backCmd)
    graphics.addCommand(mirrors, exitCmd)
    graphics.addCommand(mirrors, switch)

    graphics.append(complete, "OpenTTY " .. getAppProperty("MIDlet-Version") .. " setup is complete.\n\nYour boot entries, credentials, device name and mirror are saved.\n\nPress Finish to return to OpenTTY.")
    local finishCmd = graphics.new("command", { label = "Finish", type = "ok", priority = 1 })
    graphics.addCommand(complete, finishCmd)

    local function refreshBoot()
        graphics.clear(boot)
        for i = 1, #entries do
            graphics.append(boot, entries[i].title)
        end
    end

    local function bootNext()
        if #entries == 0 then
            alert("Config. OpenTTY", "Add a boot entry first!")
            return
        end
        writeEntries()
        forward(credentials)
    end

    graphics.handler(boot, {
        [nextCmd] = bootNext,
        [graphics.fire] = bootNext,
        [bootNew] = function ()
            graphics.SetText(entryTitle, "OpenTTY")
            graphics.SetText(entryRoot, "/")
            graphics.SetText(entryInit, "/bin/init")
            forward(entry)
        end,
        [bootRemove] = function (chosen)
            for i = 1, #entries do
                if entries[i].title == chosen then
                    table.remove(entries, i)
                    writeEntries()
                    refreshBoot()
                    return
                end
            end
        end,
        [bootManual] = function ()
            graphics.SetText(editor, io.read("/boot/grub.cfg") or "")
            forward(editor)
        end,
        [backCmd] = back,
        [exitCmd] = finish,
        [switch] = graphics.taskmngr
    })

    graphics.handler(entry, {
        [entryAdd] = function (title, root, init)
            title, root, init = string.trim(title), string.trim(root), string.trim(init)
            if title == "" or root == "" or init == "" then
                alert("Boot Entry", "Missing data!")
                return
            end
            table.insert(entries, { title = title, root = root, init = init })
            writeEntries()
            refreshBoot()
            back()
        end,
        [backCmd] = back,
        [exitCmd] = finish,
        [switch] = graphics.taskmngr
    })

    graphics.handler(editor, {
        [editorSave] = function (value)
            value = string.trim(value or graphics.GetText(editor))
            if value == "" then
                alert("Boot Config", "Missing boot config!")
                return
            end
            if not string.find(value, "menuentry") then
                alert("Boot Config", "Add a boot entry first!")
                return
            end
            io.write(value, "/boot/grub.cfg")
            parseEntries()
            refreshBoot()
            back()
        end,
        [backCmd] = back,
        [exitCmd] = finish,
        [switch] = graphics.taskmngr
    })

    graphics.handler(credentials, {
        [nextCmd] = function (user, old, new)
            user = string.trim(user or "")
            old = string.trim(old or "")
            new = string.trim(new or "")
            if user == "" then
                alert("Credentials", "Missing credentials!")
                return
            end
            if user == "root" then
                alert("Credentials", "Invalid username!")
                return
            end
            if user ~= currentUser then
                io.write(user, "/home/OpenRMS")
                os.setenv("USER", user)
                currentUser = user
            end
            if new ~= "" then
                if os.getuid() == 0 then
                    if old ~= "" and os.request(1, "passwd", old) ~= true then
                        alert("Credentials", "Permission denied: wrong current password.")
                        return
                    end
                    if old == "" then old = "root" end
                end
                local ok, status = pcall(os.request, 1, "passwd", { ["old"] = old, ["new"] = new })
                if not ok or status ~= 0 then
                    if status == 13 then alert("Credentials", "Permission denied: wrong current password.")
                    elseif status == 2 then alert("Credentials", "Invalid password input.")
                    else alert("Credentials", "Failed to change password.") end
                    return
                end
            end
            forward(hostname)
        end,
        [backCmd] = back,
        [exitCmd] = finish,
        [switch] = graphics.taskmngr
    })

    graphics.handler(hostname, {
        [nextCmd] = function (value)
            value = string.trim(value or graphics.GetText(hostname))
            if value == "" then
                alert("Device Name", "A device name is required.")
                return
            end
            io.write(value, "/etc/hostname")
            forward(mirrors)
        end,
        [backCmd] = back,
        [exitCmd] = finish,
        [switch] = graphics.taskmngr
    })

    local function chooseMirror(choice)
        local url = "https://raw.githubusercontent.com/mrlima4095/OpenTTY-J2ME/refs/heads/main"
        if choice == "opentty.fun [default]" then url = "http://opentty.fun" end
        io.write(url, "/etc/mirror")
        forward(complete)
    end

    graphics.handler(mirrors, {
        [mirrorSelect] = chooseMirror,
        [graphics.fire] = chooseMirror,
        [backCmd] = back,
        [exitCmd] = finish,
        [switch] = graphics.taskmngr
    })

    graphics.handler(complete, {
        [finishCmd] = finish
    })

    parseEntries()
    refreshBoot()
    show(boot)
end

if os.getuid() == 0 then
    start()
else
    local gate = graphics.new("screen", "OpenTTY Setup")
    local unlock = graphics.new("command", { label = "Continue", type = "ok", priority = 1 })
    local cancel = graphics.new("command", { label = "Back", type = "back", priority = 2 })
    graphics.append(gate, "Root privileges are required to configure boot, device and mirror settings.")
    graphics.append(gate, { type = "field", label = "Root Password", value = "", length = 256, mode = "password" })
    graphics.addCommand(gate, unlock)
    graphics.addCommand(gate, cancel)
    graphics.addCommand(gate, switch)
    os.setproc("screen", gate)
    graphics.handler(gate, {
        [unlock] = function (query)
            if os.su("root", string.trim(query or "")) == 0 then
                start()
            else
                graphics.display(graphics.new("alert", "Setup", "Permission denied!", { timeout = 3000 }))
            end
        end,
        [cancel] = function ()
            if previous then graphics.display(previous) end
            os.exit(0)
        end,
        [switch] = graphics.taskmngr
    })
    graphics.display(gate)
end
