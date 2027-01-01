#!/bin/lua

-- shprxy - WebProxy remote session client and session manager.
-- Remote sessions are tracked in /var/run/webproxy.sessions and logged to
-- /var/log/messages so who/w/last can see them.

os.setproc("name", "web-proxy")

local SESSIONS = "/var/run/webproxy.sessions"
local SYSLOG = "/var/log/messages"
local HOST = "socket://opentty.fun:4096"

local function syslog(level, message)
    local line = os.date("%b %e %H:%M:%S") .. " " .. java.midlet.username .. "[webproxy]: " .. string.upper(level) .. ": " .. message .. "\n"
    local status = io.write(line, SYSLOG, "a")
    if status ~= 0 then pcall(io.write, line, "/tmp/logs", "a") end
end

local function field(line, key)
    local parts = string.split(line, " ")
    for _, part in ipairs(parts) do
        if string.startswith(part, key .. "=") then
            return string.sub(part, #key + 2)
        end
    end
    return ""
end

local function read_sessions()
    local lines = string.split(io.read(SESSIONS) or "", "\n")
    local result = {}
    for _, line in ipairs(lines) do
        if string.startswith(line, "id=") then result[#result + 1] = line end
    end
    return result
end

local function register_session(id, user, host, port)
    local entry = "id=" .. id .. " user=" .. user .. " host=" .. host .. " port=" .. port
        .. " pid=" .. tostring(os.getpid()) .. " started=" .. os.date("%Y-%m-%d %H:%M:%S")
    local status = io.write(entry .. "\n", SESSIONS, "a")
    syslog("info", "webproxy: LOGIN id=" .. id .. " user=" .. user .. " tty=webproxy" .. id
        .. " from=" .. host .. ":" .. port)
    return status
end

local function unregister_session(id)
    local remaining = {}
    local lines = read_sessions()
    for _, line in ipairs(lines) do
        if field(line, "id") ~= id then remaining[#remaining + 1] = line end
    end
    io.write(table.concat(remaining, "\n") .. (#remaining > 0 and "\n" or ""), SESSIONS)
    syslog("info", "webproxy: LOGOUT id=" .. id .. " user=" .. java.midlet.username .. " tty=webproxy" .. id)
end

local command = arg[1]

if command == "list" or command == "sessions" then
    local lines = read_sessions()
    if #lines == 0 then
        print("No remote sessions")
    else
        print("ID       USER                 FROM                    PID")
        for _, line in ipairs(lines) do
            local id = field(line, "id")
            local user = field(line, "user")
            local from = field(line, "host") .. ":" .. field(line, "port")
            print(string.sub(id .. "        ", 1, 8) .. " "
                .. string.sub(user .. "                    ", 1, 20) .. " "
                .. string.sub(from .. "                      ", 1, 21) .. " "
                .. field(line, "pid"))
        end
    end
    os.exit(0)
elseif command == "kick" or command == "remove" then
    local target = arg[2]
    if not target then
        print("Usage: shprxy kick <session-id|user>")
        os.exit(2)
    end
    local lines = read_sessions()
    local removed = 0
    for _, line in ipairs(lines) do
        local id = field(line, "id")
        local user = field(line, "user")
        local pid = field(line, "pid")
        if id == target or user == target then
            if pid ~= "" then pcall(os.request, 1, "sendsig", { pid = pid, signal = "9" }) end
            unregister_session(id)
            removed = removed + 1
            print("Removed session " .. id .. " (" .. user .. ")")
        end
    end
    if removed == 0 then
        print("shprxy: no such session: " .. target)
        os.exit(1)
    end
    os.exit(0)
elseif command == "logs" then
    local lines = string.split(io.read(SYSLOG) or "", "\n")
    local found = 0
    for _, line in ipairs(lines) do
        if string.find(line, "webproxy", 1, true) then
            print(line)
            found = found + 1
        end
    end
    if found == 0 then print("No WebProxy logs") end
    os.exit(0)
end

local scope = { PWD = "/home/", USER = java.midlet.username, ROOT = "/", ALIAS = {} }
local username = command or io.read((os.getuid() == 0 and "/root/" or "/home/") .. ".shprxy")

local function app()
    local ok, conn, i, o = pcall(socket.connect, HOST)
    if not ok then
        print(arg[0] .. ": " .. tostring(conn))
        os.exit(101)
    end

    local address, port = socket.device(conn)
    local peer_host, peer_port = "unknown", "0"
    local pok, paddr, pport = pcall(socket.peer, conn)
    if pok and paddr then peer_host, peer_port = tostring(paddr), tostring(pport) end
    local _ = io.read(i)

    io.write(username .. "\n", o)
    local reply = io.read(i)
    if not string.startswith(reply, "Connected. Your ID is ") then
        print("shprxy: " .. string.trim(tostring(reply)))
        pcall(io.close, conn, i, o)
        os.exit(1)
    end

    local id = string.trim(string.sub(reply, 22))

    print("WebProxy ID: " .. id)

    os.setproc("id", id)
    os.setproc("passwd", username)
    os.setproc("name", "web-proxy")

    register_session(id, username, peer_host, peer_port)
    syslog("info", "webproxy: connected local=" .. tostring(address) .. ":" .. tostring(port) .. " id=" .. id)

    os.scope(scope)

    local bkp_stdout = io.stdout
    io.setstdout(o)

    pcall(function ()
        while true do
            local cmd = string.trim(io.read(i))

            if cmd ~= "" then
                local _ = pcall(os.execute, cmd)
            else break end
        end
    end)

    io.setstdout(bkp_stdout)

    unregister_session(id)
    pcall(io.close, conn, i, o)
    print("WebProxy -> Server disconnected")
    os.exit()
end

if username and username ~= "" then java.run(app, "WebProxy")
else print("shprxy: usage: shprxy [username|list|kick ID|logs]") os.exit(2) end
