#!/bin/lua

-- log - OpenTTY syslog facility.
-- Messages are appended to /var/log/messages (or /tmp/logs if VFS is
-- unavailable). Services can also reach this logger through os.request().

os.setproc("name", "log")

local SYSLOG = "/var/log/messages"
local FALLBACK = "/tmp/logs"
local LEVELS = "info|notice|warn|error|debug|trace|auth|daemon"

local function current_user()
    local name = os.scope()["USER"]
    if type(name) ~= "string" then name = java.midlet.username end
    return name
end

local function hostname()
    local name = string.trim(io.read("/etc/hostname") or "")
    if name == "" then name = "localhost" end
    return name
end

local function read_log()
    local content = io.read(SYSLOG) or ""
    if content == "" then content = io.read(FALLBACK) or "" end
    return content
end

local function lines_of(text)
    local result = {}
    local parts = string.split(text, "\n")
    for _, line in ipairs(parts) do
        if line ~= "" then result[#result + 1] = line end
    end
    return result
end

local function is_level(value)
    return value == "info" or value == "notice" or value == "warn" or value == "error"
        or value == "debug" or value == "trace" or value == "auth" or value == "daemon"
end

local function syslog(level, tag, message)
    level = string.lower(tostring(level or "info"))
    if not is_level(level) then level = "info" end
    tag = tostring(tag or current_user())
    message = tostring(message or "")
    local stamp = os.date("%b %e %H:%M:%S")
    local line = stamp .. " " .. hostname() .. " " .. tag .. "[" .. tostring(os.getpid()) .. "]: " .. string.upper(level) .. ": " .. message
    local status = io.write(line .. "\n", SYSLOG, "a")
    if status ~= 0 then
        status = io.write(line .. "\n", FALLBACK, "a")
    end
    return status
end

local function usage()
    print("Usage: log add LEVEL MESSAGE")
    print("       log read [LINES] | tail [LINES] | grep PATTERN")
    print("       log swap [FILE] | clear | view")
    print("Levels: " .. LEVELS)
end

local function rotate(target)
    target = target or "/var/log/messages.1"
    local content = read_log()
    if content == "" then
        print("log: no messages to rotate")
        return 1
    end
    local status = io.write(content, os.join(target))
    if status ~= 0 then
        print("log: cannot write " .. tostring(target))
        return status
    end
    pcall(os.remove, SYSLOG)
    pcall(os.remove, FALLBACK)
    return 0
end

local function view()
    local content = read_log()
    if content == "" then
        print("No logs on session")
        return 0
    end
    local previous = graphics.getCurrent()
    local screen = graphics.new("screen", "System Logs")
    local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
    local switch = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })
    graphics.append(screen, content)
    graphics.addCommand(screen, back)
    graphics.addCommand(screen, switch)
    graphics.handler(screen, {
        [back] = function ()
            graphics.display(previous)
            os.exit(0)
        end,
        [switch] = graphics.taskmngr
    })
    os.setproc("screen", screen)
    graphics.display(screen)
end

local command = arg[1]

if command == "--deamon" then
    os.setproc("name", "syslogd")
    return function (payload, args, scope, pid, uid)
        if payload == "add" or payload == "log" then
            local level = args and args[1] or "info"
            local tag = args and args[2] or "service"
            local message = args and args[3] or ""
            return syslog(level, tag, message)
        elseif payload == "read" then
            return read_log()
        elseif payload == "swap" then
            return rotate(args and args[1])
        end
        return 0
    end
elseif command == "add" or is_level(command) then
    local level, tag, message
    if command == "add" then
        level = arg[2]
        tag = arg[3]
        local parts = {}
        local j = 4
        while j <= #arg do
            parts[#parts + 1] = tostring(arg[j])
            j = j + 1
        end
        message = table.concat(parts, " ")
    else
        level = command
        tag = current_user()
        local parts = {}
        local j = 2
        while j <= #arg do
            parts[#parts + 1] = tostring(arg[j])
            j = j + 1
        end
        message = table.concat(parts, " ")
    end
    if not level or not message or message == "" then
        usage()
        os.exit(2)
    end
    os.exit(syslog(level, tag, message))
elseif command == "read" or command == "tail" then
    local content = read_log()
    local lines = lines_of(content)
    local count = tonumber(arg[2])
    if count and count > 0 and #lines > count then
        local from = #lines - count + 1
        local slice = {}
        local j = from
        while j <= #lines do
            slice[#slice + 1] = lines[j]
            j = j + 1
        end
        lines = slice
    end
    if #lines == 0 then print("No logs on session") else print(table.concat(lines, "\n")) end
elseif command == "grep" then
    if not arg[2] then
        usage()
        os.exit(2)
    end
    local lines = lines_of(read_log())
    local found = 0
    for _, line in ipairs(lines) do
        if string.find(line, arg[2], 1, true) then
            print(line)
            found = found + 1
        end
    end
    if found == 0 then os.exit(1) end
elseif command == "swap" then
    os.exit(rotate(arg[2]))
elseif command == "clear" then
    pcall(os.remove, SYSLOG)
    pcall(os.remove, FALLBACK)
    print("log: cleared")
elseif command == "view" then
    view()
elseif command == "help" or command == "-h" or command == "--help" then
    usage()
else
    usage()
    os.exit(2)
end
