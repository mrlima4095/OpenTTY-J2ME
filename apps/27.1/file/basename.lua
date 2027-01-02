#!/bin/lua

local libcore = require("libcore")

os.setproc("name", "basename")

local path = arg[1]
if not path then
    print("basename: usage: basename PATH [SUFFIX]")
    os.exit(2)
end

local base = libcore.basename(path)
local suffix = arg[2]
if suffix and string.len(suffix) > 0 and string.endswith(base, suffix) then
    base = string.sub(base, 1, string.len(base) - string.len(suffix))
end
print(base)
