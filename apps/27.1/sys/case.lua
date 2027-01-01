#!/bin/lua

-- Legacy `case [!]METHOD (EXPR) COMMAND` conditional command from 1.12-1.16.
-- Supported methods: file, root, key, alias, trace, screen, thread, user, passwd.

local legacy = require("legacy")

os.setproc("name", "case")

local parts = {}
for i = 1, #arg do
    if arg[i] then parts[#parts + 1] = tostring(arg[i]) end
end

local status = legacy.case_args(table.concat(parts, " "))
os.exit(status or 0)
