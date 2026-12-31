#!/bin/lua

-- Smart `cp`: `cp -r SRC DIR` copies SRC into DIR using SRC's basename,
-- while `cp SRC DIR/file` writes directly to DIR/file.

local posix = require("posix")
local okcore, libcore = pcall(require, "libcore")

os.setproc("name", "cp")

local function errmsg(status)
    if okcore and libcore then
        local msg = libcore.errormsg(status)
        if msg then return msg end
    end
    return "error " .. tostring(status)
end

local function usage()
    print("Usage: cp [-r] SOURCE... DEST")
    print("  -r, -R    copy directories recursively")
end

local recursive = false
local items = {}
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-r" or a == "-R" or a == "-a" then
        recursive = true
    elseif a == "-h" or a == "--help" then
        usage()
        os.exit(0)
    elseif string.startswith(a, "-") and string.len(a) > 1 then
        print("cp: invalid option -- " .. string.sub(a, 2))
        os.exit(2)
    else
        items[#items + 1] = a
    end
    i = i + 1
end

if #items == 0 then
    usage()
    os.exit(2)
end

local sources, dest = {}, nil
if #items == 1 then
    sources[1] = items[1]
    dest = items[1] .. "-copy"
else
    for j = 1, #items - 1 do sources[j] = items[j] end
    dest = items[#items]
end

local dest_is_dir = posix.isdir(dest)

local function copy_file(src, target)
    local status = io.copy(src, target)
    if status ~= 0 then
        print("cp: " .. src .. ": " .. errmsg(status))
        return false
    end
    return true
end

local function copy_dir(src, target)
    local status = os.mkdir(target)
    if status ~= 0 and status ~= 128 then
        print("cp: " .. target .. ": " .. errmsg(status))
        return false
    end
    local entries = posix.entries(src)
    for _, entry in pairs(entries) do
        local child = src .. "/" .. entry
        local next_target = target .. "/" .. entry
        if string.endswith(entry, "/") then
            if not recursive then
                print("cp: -r not specified; omitting directory " .. src)
                return false
            end
            local clean = string.sub(entry, 1, string.len(entry) - 1)
            if not copy_dir(src .. "/" .. clean, target .. "/" .. clean) then return false end
        else
            if not copy_file(child, next_target) then return false end
        end
    end
    return true
end

for j = 1, #sources do
    local src = posix.norm(sources[j])
    local target = dest_is_dir and posix.norm(dest .. "/" .. posix.basename(src)) or posix.norm(dest)
    if #sources > 1 and not dest_is_dir then
        print("cp: target " .. dest .. " is not a directory")
        os.exit(1)
    end
    if posix.isdir(src) then
        if not recursive then
            print("cp: -r not specified; omitting directory " .. sources[j])
            os.exit(1)
        end
        if not copy_dir(src, target) then os.exit(1) end
    else
        if not copy_file(src, target) then os.exit(1) end
    end
end
