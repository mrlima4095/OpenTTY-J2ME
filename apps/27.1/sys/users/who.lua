#!/bin/lua

-- who - Show local and remote users currently on the system.

os.setproc("name", "who")

local SESSIONS = "/var/run/webproxy.sessions"

local function field(line, key)
    local parts = string.split(line, " ")
    for _, part in ipairs(parts) do
        if string.startswith(part, key .. "=") then
            return string.sub(part, #key + 2)
        end
    end
    return ""
end

local function status_of(pid)
    local content = io.read("/proc/" .. pid .. "/status") or ""
    local result = {}
    local lines = string.split(content, "\n")
    for _, line in ipairs(lines) do
        local tab = string.find(line, "\t", 1, true)
        if tab then
            result[string.sub(line, 1, tab - 1)] = string.sub(line, tab + 1)
        end
    end
    return result
end

local function floor(value)
    return value - (value % 1)
end

local function elapsed(seconds)
    local n = tonumber(seconds) or 0
    if n < 60 then return floor(n) .. "s" end
    if n < 3600 then return floor(n / 60) .. "m" end
    if n < 86400 then return floor(n / 3600) .. "h" .. floor((n % 3600) / 60) .. "m" end
    return floor(n / 86400) .. "d"
end

local rows = {}

local procs = os.getproc()
for pid, name in pairs(procs) do
    local st = status_of(pid)
    local owner = st["Owner"]
    if type(owner) ~= "string" or owner == "" then owner = java.midlet.username end
    local pname = st["Name"] or tostring(name or "")
    local tty = string.find(pname, "xterm", 1, true) and "console" or "shell"
    rows[#rows + 1] = {
        user = owner,
        tty = tty,
        from = "local",
        idle = elapsed(st["Utime"]),
        pid = pid,
        what = pname
    }
end

local session_text = io.read(SESSIONS) or ""
local lines = string.split(session_text, "\n")
for _, line in ipairs(lines) do
    if string.startswith(line, "id=") then
        rows[#rows + 1] = {
            user = field(line, "user"),
            tty = "webproxy" .. field(line, "id"),
            from = field(line, "host") .. ":" .. field(line, "port"),
            idle = elapsed(field(line, "age")),
            pid = field(line, "pid"),
            what = "web-proxy"
        }
    end
end

table.sort(rows, function (a, b) return a.user < b.user end)

print("USER                 TTY           FROM              IDLE     PID")
for _, r in ipairs(rows) do
    local user = string.sub(r.user .. "                    ", 1, 20)
    local tty = string.sub(r.tty .. "             ", 1, 13)
    local from = string.sub(r.from .. "                ", 1, 16)
    local idle = string.sub(r.idle .. "        ", 1, 8)
    print(user .. " " .. tty .. " " .. from .. " " .. idle .. " " .. r.pid)
end
