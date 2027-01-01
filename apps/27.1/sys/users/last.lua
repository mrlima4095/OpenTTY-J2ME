#!/bin/lua

-- last - Show login/logout history from the syslog (/var/log/messages).

os.setproc("name", "last")

local SYSLOG = "/var/log/messages"

local limit = nil
local filter = nil
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-n" and arg[i + 1] then
        limit = tonumber(arg[i + 1])
        i = i + 1
    elseif a == "-h" or a == "--help" then
        print("Usage: last [-n COUNT] [user]")
        os.exit(0)
    elseif not filter then
        filter = a
    end
    i = i + 1
end

local lines = string.split(io.read(SYSLOG) or "", "\n")
local events = {}

for _, line in ipairs(lines) do
    if string.find(line, "webproxy", 1, true) or string.find(line, "login", 1, true)
        or string.find(line, "session", 1, true) then
        local user = string.match(line, "user=([^ ]+)")
        local tty = string.match(line, "tty=([^ ]+)")
        local host = string.match(line, "from=([^ ]+)")
        local action = string.find(line, "LOGOUT", 1, true) and "LOGOUT" or "LOGIN"
        if not user then
            local parts = string.split(line, " ")
            user = parts[6] or java.midlet.username
        end
        if not filter or string.find(user, filter, 1, true) then
            local stamp = string.sub(line, 1, 15)
            events[#events + 1] = {
                user = user,
                tty = tty or "console",
                host = host or "local",
                stamp = stamp,
                action = action
            }
        end
    end
end

-- Most recent first, like classic last(1).
local reversed = {}
for j = #events, 1, -1 do
    reversed[#reversed + 1] = events[j]
    if limit and #reversed >= limit then break end
end

local count = 0
for _, e in ipairs(reversed) do
    count = count + 1
    print(string.sub(e.user .. "              ", 1, 13) .. " "
        .. string.sub(e.tty .. "             ", 1, 12) .. " "
        .. string.sub(e.host .. "                  ", 1, 19) .. " "
        .. e.stamp .. " " .. e.action)
end

if count == 0 then print("No login records") end
