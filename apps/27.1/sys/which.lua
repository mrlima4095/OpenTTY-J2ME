#!/bin/lua

local libcore = require("libcore")

os.setproc("name", "which")

if #arg == 0 then
    print("which: usage: which COMMAND...")
    os.exit(2)
end

local status = 0
for i = 1, #arg do
    local path = libcore.find_program(arg[i])
    if path then print(path)
    else status = 1 end
end
os.exit(status)
