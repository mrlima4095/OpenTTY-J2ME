#!/bin/lua

-- Build and run command lines from the current output buffer (or -f FILE).
-- Batches keep each command short enough for J2ME command-line limits.

local libcore = require("libcore")

os.setproc("name", "xargs")

local batch = 8
local source = nil
local cmd = {}
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-n" and arg[i + 1] then
        local n = tonumber(arg[i + 1])
        if not n or n < 1 then
            print("xargs: invalid -n value")
            os.exit(2)
        end
        batch = n
        i = i + 2
    elseif a == "-f" and arg[i + 1] then
        source = arg[i + 1]
        i = i + 2
    elseif a == "-h" or a == "--help" then
        print("Usage: xargs [-n COUNT] [-f FILE] [COMMAND ...]")
        os.exit(0)
    else
        cmd[#cmd + 1] = a
        i = i + 1
    end
end

local content
if source then
    content = libcore.file_content(source)
    if not content then
        print("xargs: " .. source .. ": not found")
        os.exit(127)
    end
else
    content = io.read() or ""
end

local words = {}
local j = 1
while j <= string.len(content) do
    local ch = string.sub(content, j, j)
    if ch == " " or ch == "\t" or ch == "\n" or ch == "\r" then
        j = j + 1
    else
        local start = j
        while j <= string.len(content) do
            local c = string.sub(content, j, j)
            if c == " " or c == "\t" or c == "\n" or c == "\r" then break end
            j = j + 1
        end
        words[#words + 1] = string.sub(content, start, j - 1)
    end
end

if #cmd == 0 then cmd = { "echo" } end
local prefix = table.concat(cmd, " ")
if #words == 0 then os.exit(0) end

local status = 0
local index = 1
while index <= #words do
    local parts = {}
    local last = index + batch - 1
    if last > #words then last = #words end
    for k = index, last do
        parts[#parts + 1] = words[k]
    end
    local line = prefix .. " " .. table.concat(parts, " ")
    status = os.execute(line) or 0
    if status ~= 0 then os.exit(status) end
    index = index + batch
end
os.exit(status)
