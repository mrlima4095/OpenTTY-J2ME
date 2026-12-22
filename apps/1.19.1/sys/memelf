#!/bin/lua

-- memelf: query or set the max RAM (in KB) of the ELF emulator.
-- Usage: memelf          -> show the current value
--        memelf <kb>     -> set the max RAM (applies to ELFs started later)

os.setproc("name", "memelf")

local function show(kb)
    print("memelf: max ELF RAM = " .. kb .. " KB")
end

if arg[1] then
    local kb = tonumber(arg[1])
    if not kb then
        print("memelf: invalid value (a number in KB is expected): " .. arg[1])
        os.exit(2)
    end
    local res = os.request(1, "memory", kb)
    if type(res) == "number" and res >= 256 then
        show(res)
    else
        print("memelf: failed to set memory (" .. tostring(res) .. ")")
        os.exit(1)
    end
else
    show(os.request(1, "memory"))
end