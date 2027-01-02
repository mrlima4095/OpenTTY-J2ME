#!/bin/lua

-- Run a command as root or another user after verifying the admin password.
-- Failed authentication attempts are logged to /var/log/sudo.log.

os.setproc("name", "sudo")

local previous = nil

local function log_failure(user, target)
    local line = "sudo: authentication failure; user=" .. tostring(user) .. " target=" .. tostring(target) .. "\n"
    io.write(line, "/var/log/sudo.log", "a")
end

local function usage()
    print("Usage: sudo [-u user] [-e [file]] [-v] [command ...]")
end

local target = "root"
local edit_mode = false
local validate = false
local command_args = {}
local i = 1

while i <= #arg do
    local a = tostring(arg[i])
    if a == "-u" and arg[i + 1] then
        target = tostring(arg[i + 1])
        i = i + 2
    elseif a == "-e" then
        edit_mode = true
        i = i + 1
    elseif a == "-v" then
        validate = true
        i = i + 1
    elseif a == "-h" or a == "--help" then
        usage()
        os.exit(0)
    else
        command_args[#command_args + 1] = a
        i = i + 1
    end
end

if os.getuid(target) == -1 then
    print("sudo: unknown user: " .. target)
    os.exit(1)
end

if not validate and not edit_mode and #command_args == 0 then
    usage()
    os.exit(2)
end

local scope = os.scope()
local username = scope["USER"]
if type(username) ~= "string" then username = java.midlet.username end

local function run_as_target()
    local status = 0

    if target ~= "root" then
        -- The admin password was verified; switch to the requested user.
        os.su(target)
    end

    if validate then
        if target ~= "root" then os.su(username) end
        graphics.display(previous)
        os.exit(0)
    end

    if edit_mode then
        local file = command_args[1]
        if not file then
            if target ~= "root" then os.su(username) end
            graphics.display(previous)
            print("sudo: -e requires a file")
            os.exit(2)
        end
        local original = io.read(file) or ""

        local editor = graphics.new("edit", "sudo -e " .. file)
        graphics.SetText(editor, original)
        local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
        local save = graphics.new("command", { label = "Save", type = "ok", priority = 1 })
        graphics.addCommand(editor, back)
        graphics.addCommand(editor, save)
        graphics.handler(editor, {
            [back] = function ()
                if target ~= "root" then os.su(username) end
                graphics.display(previous)
                os.exit(1)
            end,
            [save] = function ()
                local content = graphics.GetText(editor)
                local write_status = io.write(content, file)
                if target ~= "root" then os.su(username) end
                graphics.display(previous)
                os.exit(write_status)
            end
        })
        graphics.display(editor)
        return
    end

    local cmd = command_args[1]
    local j = 2
    while j <= #command_args do
        cmd = cmd .. " " .. command_args[j]
        j = j + 1
    end

    graphics.display(previous)
    status = os.execute(cmd)
    if target ~= "root" then os.su(username) end
    os.exit(status)
end

previous = graphics.getCurrent()
local screen = graphics.new("screen", "OpenTTY " .. getAppProperty("MIDlet-Version"))
local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
local run = graphics.new("command", { label = "Run", type = "screen", priority = 1 })

graphics.append(screen, { type = "field", label = "[sudo] password for " .. java.midlet.username, value = "", mode = "password" })
graphics.addCommand(screen, back)
graphics.addCommand(screen, run)
graphics.handler(screen, {
    [back] = function ()
        graphics.display(previous)
        os.exit(1)
    end,
    [run] = function (query)
        local status = os.su("root", query)
        if status ~= 0 then
            graphics.display(previous)
            log_failure(username, target)
            print("Permission denied!")
            os.exit(13)
        end
        graphics.display(previous)
        run_as_target()
    end
})

os.setproc("screen", screen)
graphics.display(screen)
