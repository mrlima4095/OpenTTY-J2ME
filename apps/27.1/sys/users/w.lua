#!/bin/lua

-- w - Show who is logged in and what they are doing.

os.setproc("name", "w")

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
    return floor(n / 3600) .. "h" .. floor((n % 3600) / 60) .. "m"
end

local uptime = tonumber(io.read("/proc/uptime") or "0") or 0
local load = string.trim(io.read("/proc/loadavg") or "0.00 0.00 0.00")
local procs = os.getproc()
local count = 0
for _ in pairs(procs) do count = count + 1 end

print(os.date("%H:%M:%S") .. " up " .. elapsed(uptime) .. ", " .. count .. " users, load average: " .. load)
print("USER                 TTY           FROM              IDLE     WHAT")

local rows = {}
for pid, name in pairs(procs) do
    local st = status_of(pid)
    local owner = st["Owner"]
    if type(owner) ~= "string" or owner == "" then owner = java.midlet.username end
    local pname = st["Name"] or tostring(name or "")
    rows[#rows + 1] = {
        user = owner,
        tty = string.find(pname, "xterm", 1, true) and "console" or "shell",
        from = "local",
        idle = elapsed(st["Utime"]),
        what = pname
    }
end

local lines = string.split(io.read(SESSIONS) or "", "\n")
for _, line in ipairs(lines) do
    if string.startswith(line, "id=") then
        rows[#rows + 1] = {
            user = field(line, "user"),
            tty = "webproxy" .. field(line, "id"),
            from = field(line, "host") .. ":" .. field(line, "port"),
            idle = elapsed(field(line, "age")),
            what = "web-proxy"
        }
    end
end

table.sort(rows, function (a, b) return a.user < b.user end)

for _, r in ipairs(rows) do
    print(string.sub(r.user .. "                    ", 1, 20) .. " "
        .. string.sub(r.tty .. "             ", 1, 13) .. " "
        .. string.sub(r.from .. "                ", 1, 16) .. " "
        .. string.sub(r.idle .. "        ", 1, 8) .. " "
        .. r.what)
end
