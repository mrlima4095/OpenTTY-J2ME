#!/bin/lua

-- find - search for files and directories.
-- Supports -name GLOB, -iname GLOB, -type f|d and -maxdepth N.
-- Without options, lists every entry under the given paths (default ".").

os.setproc("name", "find")

local function usage()
    print("Usage: find [PATH...] [-name GLOB] [-iname GLOB] [-type f|d] [-maxdepth N]")
end

local function glob_match(pattern, text)
    -- Simple glob supporting * and ?.
    local function match(pi, ti)
        while pi <= string.len(pattern) do
            local pc = string.sub(pattern, pi, pi)
            if pc == "*" then
                for k = ti, string.len(text) + 1 do
                    if match(pi + 1, k) then return true end
                end
                return false
            elseif pc == "?" then
                if ti > string.len(text) then return false end
                pi = pi + 1
                ti = ti + 1
            else
                if string.sub(text, ti, ti) ~= pc then return false end
                pi = pi + 1
                ti = ti + 1
            end
        end
        return ti > string.len(text)
    end
    return match(1, 1)
end

local name_filter = nil
local type_filter = nil
local maxdepth = nil
local paths = {}
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "-name" and arg[i + 1] then
        name_filter = tostring(arg[i + 1])
        i = i + 1
    elseif a == "-iname" and arg[i + 1] then
        name_filter = string.lower(tostring(arg[i + 1]))
        i = i + 1
    elseif a == "-type" and arg[i + 1] then
        type_filter = tostring(arg[i + 1])
        i = i + 1
    elseif a == "-maxdepth" and arg[i + 1] then
        maxdepth = tonumber(arg[i + 1])
        i = i + 1
    elseif a == "-h" or a == "--help" then
        usage()
        os.exit(0)
    elseif string.startswith(a, "-") and string.len(a) > 1 then
        print("find: unknown option -- " .. a)
        usage()
        os.exit(2)
    else
        paths[#paths + 1] = a
    end
    i = i + 1
end

if #paths == 0 then paths[1] = "." end

local base_lower = name_filter and name_filter == string.lower(name_filter)

local function match_name(name)
    if name_filter == nil then return true end
    local target = base_lower and name or string.lower(name)
    return glob_match(name_filter, target) or glob_match(name_filter, string.lower(name))
end

local function walk(path, depth)
    if maxdepth and depth > maxdepth then return end
    local entries = io.dirs(path)
    if type(entries) ~= "table" then return end
    local names = {}
    for _, entry in pairs(entries) do
        if type(entry) == "string" and entry ~= "" then
            names[#names + 1] = entry
        end
    end
    table.sort(names)
    for _, entry in ipairs(names) do
        local is_dir = string.endswith(entry, "/")
        local clean = is_dir and string.sub(entry, 1, string.len(entry) - 1) or entry
        local child = string.endswith(path, "/") and (path .. clean) or (path .. "/" .. clean)
        local type_ok = (type_filter == nil)
            or (type_filter == "d" and is_dir)
            or (type_filter == "f" and not is_dir)
        if type_ok and match_name(clean) then
            print(child)
        end
        if is_dir then
            local next_depth = depth + 1
            if maxdepth == nil or next_depth <= maxdepth then
                walk(child .. "/", next_depth)
            end
        end
    end
end

for _, path in ipairs(paths) do
    local resolved = os.join(path)
    walk(resolved, 0)
end
