#!/bin/lua

-- Shared implementation for `test` and `[`.

local libcore = require("libcore")

local bracket = arg[0] == "/bin/["
os.setproc("name", bracket and "[" or "test")

if bracket then
    if #arg == 0 or arg[#arg] ~= "]" then
        print("[: missing ']'")
        os.exit(2)
    end
end

if libcore.eval(arg) then os.exit(0) else os.exit(1) end
