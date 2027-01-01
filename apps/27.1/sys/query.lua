#!/bin/lua

-- Legacy `query <host[:port]> <data>` command used by 1.9-1.16 INI packages.
-- The response is routed through $QUERY ("show", "nano", or an RMS name).

local legacy = require("legacy")

os.setproc("name", "query")

local parts = {}
for i = 1, #arg do
    if arg[i] then parts[#parts + 1] = tostring(arg[i]) end
end

local status = legacy.query_args(table.concat(parts, " "))
os.exit(status or 0)
