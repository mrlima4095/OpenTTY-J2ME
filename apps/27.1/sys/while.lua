#!/bin/lua

-- Single-line `while` for /bin/sh scripts:
--   while test -e /tmp/flag ; do echo waiting ; done
-- Iterations are bounded so a stuck condition cannot freeze the device.

local libcore = require("libcore")

os.setproc("name", "while")

local limit = 200
local cond, body = {}, {}
local stage = 1
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-n" and arg[i + 1] then
        local n = tonumber(arg[i + 1])
        if n and n > 0 then limit = n end
        i = i + 2
    elseif a == "do" then
        stage = 2
        i = i + 1
    elseif stage == 1 then
        cond[#cond + 1] = a
        i = i + 1
    else
        body[#body + 1] = a
        i = i + 1
    end
end

local command = libcore.command(body)
if #cond == 0 or command == "" then
    print("Usage: while [-n LIMIT] CONDITION ; do COMMAND [; done]")
    os.exit(2)
end

local expr = libcore.condition(cond)
local status = 0
local count = 0
while libcore.eval(expr) do
    if count >= limit then
        print("while: iteration limit (" .. limit .. ") exceeded")
        os.exit(1)
    end
    status = os.execute(command) or 0
    if status ~= 0 then os.exit(status) end
    count = count + 1
end
os.exit(status)
