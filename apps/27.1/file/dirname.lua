#!/bin/lua

local posix = require("posix")

os.setproc("name", "dirname")

local path = arg[1]
if not path then
    print("dirname: usage: dirname PATH")
    os.exit(2)
end

print(posix.dirname(path))
