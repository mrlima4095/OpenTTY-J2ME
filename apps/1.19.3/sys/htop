#!/bin/lua

local function update_info(item)
    graphics.SetText(item, "Used Memory: " .. collectgarbage("count") .. "\nFree Memory: " .. collectgarbage("free") .. "\nTotal Memory: " .. collectgarbage("total"))
end
local function monitor()
    local screen = graphics.new("screen", "Monitor")
    local info = graphics.new("buffer", { label = "Memory Status:" })
    local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
    local refresh = graphics.new("command", { label = "Refresh", type = "ok", priority = 1 })
    local switch = graphics.new("command", { label = "Switch to...", type = "ok", priority = 1 })
    local handler = { [back] = function() graphics.display(graphics.db["xterm"]) os.exit() end, [refresh] = function() collectgarbage() update_info(info) end, [switch] = graphics.taskmngr }

    graphics.append(screen, info)
    graphics.addCommand(screen, back)
    graphics.addCommand(screen, refresh)
    graphics.addCommand(screen, switch)
    graphics.handler(screen, handler)

    update_info(info)
    os.setproc("screen", screen)
    graphics.display(screen)
end

os.setproc("name", "monitor")
monitor()