#!/bin/lua

-- Single-line `if` for /bin/sh scripts:
--   if test -f /etc/profile ; then . /etc/profile ; fi
--   if [ -d /home/opentty ] then echo found ; else echo missing ; fi

local libcore = require("libcore")

os.setproc("name", "if")

local cond, then_cmd, else_cmd = {}, {}, {}
local stage = 1
for i = 1, #arg do
    local a = tostring(arg[i])
    if a == "then" then stage = 2
    elseif a == "else" then stage = 3
    elseif stage == 1 then cond[#cond + 1] = a
    elseif stage == 2 then then_cmd[#then_cmd + 1] = a
    else else_cmd[#else_cmd + 1] = a end
end

if #cond == 0 or #then_cmd == 0 then
    print("Usage: if CONDITION ; then COMMAND [; else COMMAND] [; fi]")
    os.exit(2)
end

local cmd = libcore.eval(libcore.condition(cond)) and libcore.command(then_cmd) or libcore.command(else_cmd)
if cmd == "" then os.exit(0) end

local status = os.execute(cmd)
os.exit(status or 0)
