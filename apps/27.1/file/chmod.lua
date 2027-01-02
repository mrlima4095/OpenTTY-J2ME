#!/bin/lua

local libcore = require("libcore")

local function usage()
    print("chmod: usage: chmod MODE FILE...")
    os.exit(2)
end

local function parseOctal(text)
    local value = 0
    for i = 1, string.len(text) do
        local b = string.byte(text, i)
        if b < 48 or b > 55 then return nil end
        value = value * 8 + (b - 48)
    end
    return value
end

local function formatOctal(value)
    local digits = ""
    while value > 0 do
        local d = value % 8
        digits = tostring(d) .. digits
        value = (value - d) / 8
    end
    if digits == "" then digits = "0" end
    while string.len(digits) < 4 do digits = "0" .. digits end
    return digits
end

-- Symbolic specs: [ugoa]*[+-=][rwxst]* (comma separated).
local function symbolic(current, spec)
    local mode = current
    local start = 1
    while start <= string.len(spec) do
        local comma = string.find(spec, ",", start)
        local clause = comma and string.sub(spec, start, comma - 1) or string.sub(spec, start)
        local op, perms, who = nil, "", ""
        for i = 1, string.len(clause) do
            local c = string.sub(clause, i, i)
            if c == "+" or c == "-" or c == "=" then
                op = c
                perms = string.sub(clause, i + 1)
            elseif op == nil then
                who = who .. c
            end
        end
        if op == nil then return nil end
        if who == "" then who = "a" end

        local r = string.find(perms, "r")
        local w = string.find(perms, "w")
        local x = string.find(perms, "x")
        local s = string.find(perms, "s")
        local t = string.find(perms, "t")
        local mask = 0
        if r then mask = mask + 4 end
        if w then mask = mask + 2 end
        if x then mask = mask + 1 end

        local function addBits(value, bits)
            for b = 0, 11 do
                local bit = 2 ^ b
                if (bits % (bit * 2)) >= bit and (value % (bit * 2)) < bit then
                    value = value + bit
                end
            end
            return value
        end

        local function clearBits(value, bits)
            for b = 0, 11 do
                local bit = 2 ^ b
                if (bits % (bit * 2)) >= bit and (value % (bit * 2)) >= bit then
                    value = value - bit
                end
            end
            return value
        end

        local function apply(shift, specialBit)
            local scale = 8 ^ shift
            local classMask = 7 * scale
            local target = mask * scale + specialBit
            if op == "=" then
                mode = clearBits(mode, classMask + specialBit)
                mode = addBits(mode, target)
            elseif op == "+" then
                mode = addBits(mode, target)
            else
                mode = clearBits(mode, target)
            end
        end

        -- setuid 04000 = 2048, setgid 02000 = 1024, sticky 01000 = 512.
        -- This Lua runtime does not parse leading-zero octal literals.
        local uidBit = s and 2048 or 0
        local gidBit = s and 1024 or 0
        local stickyBit = t and 512 or 0
        if string.find(who, "u") or string.find(who, "a") then apply(2, uidBit) end
        if string.find(who, "g") or string.find(who, "a") then apply(1, gidBit) end
        if string.find(who, "o") or string.find(who, "a") then apply(0, stickyBit) end

        if comma then start = comma + 1 else start = string.len(spec) + 1 end
    end
    return formatOctal(mode)
end

local function resolveMode(spec, path)
    local octal = parseOctal(spec)
    if octal ~= nil then
        if octal > 4095 then return nil end
        return formatOctal(octal)
    end
    local current = os.request(1, "perm", path)
    if type(current) ~= "table" or not current.mode then return nil end
    local base = parseOctal(current.mode)
    if not base then return nil end
    return symbolic(base, spec)
end

if #arg < 2 then usage() end
local spec = arg[1]
if #arg == 2 and (spec == "-R" or spec == "--recursive") then
    print("chmod: recursive mode is not supported")
    os.exit(3)
end

for i = 2, #arg do
    local path = os.join(arg[i])
    local mode = resolveMode(spec, path)
    if not mode then
        print("chmod: invalid mode: " .. spec)
        os.exit(2)
    end
    local status = os.request(1, "chmod", { ["path"] = path, ["mode"] = mode })
    if status > 0 then
        local message = libcore.errormsg(status)
        if status == 128 then message = "file exists" end
        print("chmod: " .. arg[i] .. ": " .. message)
        os.exit(status)
    end
end
