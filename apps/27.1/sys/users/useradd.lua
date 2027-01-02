#!/bin/lua

local libcore = require("libcore")

local function usage()
    print("useradd: usage: useradd [-p PASS] [-h HOME] [-s SHELL] USER[:PASS[:HOME[:SHELL]]]")
    os.exit(2)
end

local pass, home, shell
local users = {}
local i = 1
while i <= #arg do
    local a = arg[i]
    if a == "-p" or a == "--pass" then
        i = i + 1
        if i > #arg then usage() end
        pass = arg[i]
    elseif a == "-h" or a == "--home" then
        i = i + 1
        if i > #arg then usage() end
        home = arg[i]
    elseif a == "-s" or a == "--shell" then
        i = i + 1
        if i > #arg then usage() end
        shell = arg[i]
    elseif string.startswith(a, "-") then
        usage()
    else
        users[#users + 1] = a
    end
    i = i + 1
end

if #users == 0 then usage() end
if os.getuid() > 0 then
    print("useradd: permission denied")
    os.exit(13)
end

local function splitSpec(text)
    local parts = {}
    local start = 1
    while true do
        local p, q = string.find(text, ":", start)
        if not p then
            parts[#parts + 1] = string.sub(text, start)
            break
        else
            parts[#parts + 1] = string.sub(text, start, p - 1)
            start = q + 1
        end
    end
    return parts
end

for k = 1, #users do
    local parts = splitSpec(users[k])
    local name = parts[1]
    local entry = {
        ["user"] = name,
        ["pass"] = parts[2] or pass,
        ["home"] = parts[3] or home,
        ["shell"] = parts[4] or shell
    }
    local status = os.request(1, "useradd", entry)
    if status > 0 then
        local message = libcore.errormsg(status)
        if status == 128 then message = "user already exists" end
        print("useradd: " .. name .. ": " .. message)
        os.exit(status)
    end
end
