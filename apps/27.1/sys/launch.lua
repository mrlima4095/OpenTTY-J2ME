#!/bin/lua

-- Launch legacy INI packages from OpenTTY 1.9-1.16 (PackJ / importScript).
-- Usage:
--   launch [source]          Load an INI package from a path, /java/... or RMS name
--   launch -e <ini text>     Load inline INI content
--   launch -i [source]       Show name, version and description

local legacy = require("legacy")

os.setproc("name", "launch")

local what = arg[1]
if what == "-e" then
    local lines = {}
    for i = 2, #arg do
        if arg[i] then lines[#lines + 1] = tostring(arg[i]) end
    end
    os.exit(legacy.launch(nil, table.concat(lines, " ")) or 0)
elseif what == "-i" or what == "info" then
    os.exit(legacy.info(arg[2]) or 0)
elseif what then
    os.exit(legacy.launch(what) or 0)
else
    print("launch [source] | -e <ini> | -i [source]")
end
