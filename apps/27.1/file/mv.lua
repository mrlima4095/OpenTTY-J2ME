#!/bin/lua

-- Smart `mv`: `mv SRC DIR` moves SRC into DIR using SRC's basename,
-- while `mv SRC DIR/name` renames it to DIR/name. Directories are supported
-- with -r.

local posix = require("posix")
local okcore, libcore = pcall(require, "libcore")

os.setproc("name", "mv")

local function errmsg(status)
    if okcore and libcore then
        local msg = libcore.errormsg(status)
        if msg then return msg end
    end
    return "error " .. tostring(status)
end

local function usage()
    print("Usage: mv [-r] SOURCE... DEST")
    print("  -r, -R    move directories recursively")
end

local recursive = false
local items = {}
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-r" or a == "-R" or a == "-f" then
        recursive = true
    elseif a == "-h" or a == "--help" then
        usage()
        os.exit(0)
    elseif string.startswith(a, "-") and string.len(a) > 1 then
        print("mv: invalid option -- " .. string.sub(a, 2))
        os.exit(2)
    else
        items[#items + 1] = a
    end
    i = i + 1
end

if #items < 2 then
    usage()
    os.exit(2)
end

local sources, dest = {}, items[#items]
for j = 1, #items - 1 do sources[j] = items[j] end
local dest_is_dir = posix.isdir(dest)

local function copy_file(src, target)
    local status = io.copy(src, target)
    if status ~= 0 then
        print("mv: " .. src .. ": " .. errmsg(status))
        return false
    end
    return true
end

local function remove_tree(path)
    local entries = posix.entries(path)
    for _, entry in pairs(entries) do
        local child = path .. "/" .. entry
        if string.endswith(entry, "/") then
            remove_tree(string.sub(child, 1, string.len(child) - 1))
        else
            os.remove(child)
        end
    end
    os.remove(path)
end

local function copy_tree(src, target)
    local status = os.mkdir(target)
    if status ~= 0 and status ~= 128 then
        print("mv: " .. target .. ": " .. errmsg(status))
        return false
    end
    local entries = posix.entries(src)
    for _, entry in pairs(entries) do
        local child = src .. "/" .. entry
        local next_target = target .. "/" .. entry
        if string.endswith(entry, "/") then
            local clean = string.sub(entry, 1, string.len(entry) - 1)
            if not copy_tree(src .. "/" .. clean, target .. "/" .. clean) then return false end
        else
            if not copy_file(child, next_target) then return false end
            os.remove(child)
        end
    end
    return true
end

for j = 1, #sources do
    local raw = sources[j]
    local src = posix.norm(raw)
    local target = dest_is_dir and posix.norm(dest .. "/" .. posix.basename(src)) or posix.norm(dest)
    if #sources > 1 and not dest_is_dir then
        print("mv: target " .. dest .. " is not a directory")
        os.exit(1)
    end
    if src == target then
        -- Nothing to do.
    elseif posix.isdir(src) then
        if not recursive then
            print("mv: -r not specified; omitting directory " .. raw)
            os.exit(1)
        end
        if not copy_tree(src, target) then os.exit(1) end
        remove_tree(src)
    else
        local status = io.copy(src, target)
        if status ~= 0 then
            print("mv: " .. raw .. ": " .. errmsg(status))
            os.exit(status)
        end
        local removed = os.remove(src)
        if removed ~= 0 then
            print("mv: " .. raw .. ": could not remove source (" .. errmsg(removed) .. ")")
            os.exit(removed)
        end
    end
end
