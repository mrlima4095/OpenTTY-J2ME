#!/bin/lua

local libcore = require("libcore")

if #arg < 2 then
    print("chown: usage: chown OWNER[:GROUP] FILE...")
    os.exit(2)
end

if os.getuid() > 0 then
    print("chown: permission denied")
    os.exit(13)
end

local spec = arg[1]
for i = 2, #arg do
    local status = os.request(1, "chown", { ["path"] = os.join(arg[i]), ["user"] = spec })
    if status > 0 then
        local message = libcore.errormsg(status)
        if status == 128 then message = "file exists" end
        print("chown: " .. arg[i] .. ": " .. message)
        os.exit(status)
    end
end
