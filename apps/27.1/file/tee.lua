#!/bin/lua

local posix = require("posix")
local okcore, libcore = pcall(require, "libcore")

os.setproc("name", "tee")

local append = false
local files = {}
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-a" or a == "--append" then
        append = true
    elseif a == "-h" or a == "--help" then
        print("Usage: tee [-a] FILE...")
        os.exit(0)
    elseif string.startswith(a, "-") and string.len(a) > 1 then
        print("tee: invalid option -- " .. string.sub(a, 2))
        os.exit(2)
    else
        files[#files + 1] = a
    end
    i = i + 1
end

if #files == 0 then
    print("tee: usage: tee [-a] FILE...")
    os.exit(2)
end

local content = io.read() or ""
for j = 1, #files do
    local target = posix.norm(files[j])
    local status = append and io.write(content, target, "a") or io.write(content, target)
    if status ~= 0 then
        local msg = okcore and libcore and libcore.errormsg(status) or ("error " .. tostring(status))
        print("tee: " .. files[j] .. ": " .. msg)
        os.exit(status)
    end
end
if content ~= "" then print(content) end
