#!/bin/lua

local libcore = require("libcore")

os.setproc("name", "type")

local builtins = {
    ["."] = true, ["cd"] = true, ["export"] = true, ["gc"] = true,
    ["alias"] = true, ["unalias"] = true, ["setenv"] = true,
    ["true"] = true, ["if"] = true, ["while"] = true, ["test"] = true,
    ["["] = true
}

if #arg == 0 then
    print("type: usage: type NAME...")
    os.exit(2)
end

local scope = os.scope()
local aliases = scope and scope["ALIAS"]

local status = 0
for i = 1, #arg do
    local name = tostring(arg[i])
    local kind = nil
    if aliases and aliases[name] then
        kind = "aliased to " .. tostring(aliases[name])
    elseif builtins[name] then
        kind = "a shell builtin"
    else
        local path = libcore.find_program(name)
        if path then kind = path end
    end
    if kind then print(name .. " is " .. kind)
    else
        print(name .. " not found")
        status = 1
    end
end
os.exit(status)
