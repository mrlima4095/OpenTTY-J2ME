#!/bin/lua

local libcore = require("libcore")

os.setproc("name", "dirname")

local path = arg[1]
if not path then
    print("dirname: usage: dirname PATH")
    os.exit(2)
end

print(libcore.dirname(path))
