#!/bin/lua

-- smile - OpenTTY service manager.
-- Services are Lua/ELF payloads run with --deamon via the /bin/init kernel.
-- State is kept in /etc/smile/services and events go to /var/log/messages.

os.setproc("name", "smile")

local STATE = "/etc/smile/services"
local SYSLOG = "/var/log/messages"

local function syslog(level, tag, message)
    local line = os.date("%b %e %H:%M:%S") .. " " .. tag .. "[service]: " .. string.upper(level) .. ": " .. message .. "\n"
    local status = io.write(line, SYSLOG, "a")
    if status ~= 0 then pcall(io.write, line, "/tmp/logs", "a") end
end

local function load_state()
    local data = {}
    local content = io.read(STATE) or ""
    local lines = string.split(content, "\n")
    for _, line in ipairs(lines) do
        local trimmed = string.trim(line)
        if trimmed ~= "" and not string.startswith(trimmed, "#") then
            local parts = string.split(trimmed, "=")
            if #parts >= 2 then
                data[string.trim(parts[1])] = string.trim(parts[2])
            end
        end
    end
    return data
end

local function save_state(data)
    local lines = {}
    for name, path in pairs(data) do
        lines[#lines + 1] = name .. "=" .. path
    end
    table.sort(lines)
    return io.write(table.concat(lines, "\n") .. "\n", STATE)
end

local function alive(pid)
    if not pid or pid == "" then return false end
    local procs = os.getproc()
    return procs[pid] ~= nil
end

local function resolve(name)
    if string.find(name, "/", 1, true) then return os.join(name) end
    local state = load_state()
    if state[name] then return state[name] end
    return "/bin/" .. name
end

local function service_pid(name, path)
    local state = load_state()
    local pid = state[name .. ".pid"]
    if alive(pid) then return pid end

    -- Fall back to scanning the process table for a matching process name.
    local procs = os.getproc()
    for p, pname in pairs(procs) do
        local text = tostring(pname or "")
        if string.find(text, path, 1, true) or string.find(text, name, 1, true) then
            return p
        end
    end
    return nil
end

local function record(name, path, pid)
    local state = load_state()
    state[name] = path
    if pid then state[name .. ".pid"] = pid else state[name .. ".pid"] = nil end
    save_state(state)
end

local function usage()
    print("Usage: smile [start|stop|restart|reload|kill|info|logs|list] [service]")
end

if os.getuid() ~= 0 then
    print("smile: permission denied")
    os.exit(13)
end

local command = arg[1]
local name = arg[2]

if command == "--deamon" then
    os.setproc("name", "smiled")
    return function (payload, args, scope, pid, uid)
        local svc = args and args[1]
        if payload == "start" and svc then
            local path = resolve(svc)
            local res = os.request(1, "serve", path)
            if type(res) == "string" then
                syslog("error", "smile", "start " .. svc .. ": " .. res)
                return res
            end
            local newpid = service_pid(svc, path)
            record(svc, path, newpid)
            syslog("info", "smile", "started " .. svc .. " (" .. tostring(newpid) .. ")")
            return 0
        elseif (payload == "stop" or payload == "kill") and svc then
            local pid = service_pid(svc, path)
            if not pid then
                syslog("warn", "smile", "stop " .. svc .. ": not running")
                return 127
            end
            local status = os.request(1, "sendsig", { pid = pid, signal = payload == "kill" and "9" or "15" })
            record(svc, path, nil)
            syslog("info", "smile", "stopped " .. svc .. " (" .. pid .. ")")
            return status
        elseif payload == "logs" then
            return io.read(SYSLOG) or ""
        elseif payload == "list" then
            local state = load_state()
            local result = {}
            for svc, _ in pairs(state) do
                if not string.endswith(svc, ".pid") then result[#result + 1] = svc end
            end
            table.sort(result)
            return table.concat(result, "\n")
        end
        return 0
    end
elseif command == "start" or command == "restart" then
    if not name then print("smile: " .. command .. ": missing service") os.exit(2) end
    local path = resolve(name)
    if command == "restart" then
        local pid = service_pid(name, path)
        if pid then
            os.request(1, "sendsig", { pid = pid, signal = "9" })
            syslog("info", "smile", "stopped " .. name .. " (" .. pid .. ")")
        end
    end
    local res = os.request(1, "serve", path)
    if type(res) == "string" then
        print("smile: " .. name .. ": " .. res)
        syslog("error", "smile", "start " .. name .. ": " .. res)
        os.exit(1)
    end
    local pid = service_pid(name, path)
    record(name, path, pid)
    syslog("info", "smile", "started " .. name .. " (" .. tostring(pid) .. ")")
    print("smile: started " .. name .. " (pid " .. tostring(pid) .. ")")
elseif command == "stop" or command == "kill" then
    if not name then print("smile: " .. command .. ": missing service") os.exit(2) end
    local path = resolve(name)
    local pid = service_pid(name, path)
    if not pid then
        print("smile: " .. name .. ": not running")
        os.exit(127)
    end
    local status = os.request(1, "sendsig", { pid = pid, signal = command == "kill" and "9" or "15" })
    record(name, path, nil)
    syslog("info", "smile", "stopped " .. name .. " (" .. pid .. ")")
    print("smile: stopped " .. name .. " (pid " .. pid .. ")")
    os.exit(status)
elseif command == "reload" or command == "isolate" then
    if not name then print("smile: " .. command .. ": missing service") os.exit(2) end
    local path = resolve(name)
    local pid = service_pid(name, path)
    if not pid then
        print("smile: " .. name .. ": not running")
        os.exit(127)
    end
    local status = os.request(1, "sendsig", { pid = pid, signal = command == "isolate" and "19" or "1" })
    syslog("info", "smile", command .. " " .. name .. " (" .. pid .. ")")
    print("smile: " .. command .. " " .. name)
    os.exit(status)
elseif command == "info" then
    if not name then print("smile: info: missing service") os.exit(2) end
    local path = resolve(name)
    local pid = service_pid(name, path)
    print("Service: " .. name)
    print("Path:    " .. path)
    local status_text
    if pid then status_text = "running (pid " .. pid .. ")" else status_text = "stopped" end
    print("Status:  " .. status_text)
    local content = io.read(SYSLOG) or ""
    local lines = string.split(content, "\n")
    local shown = 0
    for _, line in ipairs(lines) do
        if string.find(line, name, 1, true) then
            print(line)
            shown = shown + 1
            if shown >= 10 then break end
        end
    end
elseif command == "logs" then
    local content = io.read(SYSLOG) or ""
    if name then
        local lines = string.split(content, "\n")
        local matched = {}
        for _, line in ipairs(lines) do
            if string.find(line, name, 1, true) then matched[#matched + 1] = line end
        end
        content = table.concat(matched, "\n")
    end
    if content == "" then print("No logs on session") else print(content) end
elseif command == "list" or command == "status" then
    local state = load_state()
    local names = {}
    for svc, _ in pairs(state) do
        if not string.endswith(svc, ".pid") then names[#names + 1] = svc end
    end
    table.sort(names)
    if #names == 0 then
        print("No services registered")
    else
        print("SERVICE              STATUS      PID")
        for _, svc in ipairs(names) do
            local pid = state[svc .. ".pid"]
            local running = alive(pid)
            print(string.sub(svc .. "                    ", 1, 20) .. " " .. (running and "running" or "stopped") .. "     " .. tostring(pid or "-"))
        end
    end
elseif command == "help" or command == "-h" or command == "--help" then
    usage()
else
    usage()
    os.exit(2)
end