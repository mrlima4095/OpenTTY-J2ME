#!/bin/lua

local xterm = graphics.new("screen", "OpenTTY " .. os.getenv("VERSION"))
local run = graphics.new("command", { label = "Run", type = "ok", priority = 1 })
local switchCmd = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })

local stdout = graphics.new("buffer", { label = "", value = "", style = "monospace" })
local stdin = graphics.new("field", { label = "Command", value = "", length = 256, mode = "" })

os.setproc("name", "xterm")
os.setproc("stdout", stdout)
os.setproc("screen", xterm)

io.setstdout(stdout)
io.stdin = stdin
 
local scope = os.scope()
local hostname = string.trim(io.read("/etc/hostname") or "localhost")
local previous = ""

io.write(string.env(io.read("/etc/motd")))

pcall(io.popen, os.getuid() == 0 and "/root/.profile" or "/home/.profile")

local function label() graphics.SetLabel(stdin, "[" .. scope["USER"] .. "@" .. hostname .. " " .. os.getcwd() .. "] " .. (os.getuid() == 0 and "#" or "$")) end

label()

graphics.append(xterm, stdout)
graphics.append(xterm, stdin)
graphics.addCommand(xterm, run)
graphics.addCommand(xterm, switchCmd)
graphics.handler(xterm, {
    [run] = function(command)
        if command ~= "" then
            if command == "!!" then
                graphics.SetText(stdin, previous)
                return
            end

            graphics.SetText(stdin, "")
            previous = command
            local ok, msg = pcall(os.execute, command)
            if not ok then
                print(tostring(msg))
            end
            label()
        end
    end,
    [switchCmd] = graphics.taskmngr
})
graphics.db["xterm"] = xterm
graphics.display(xterm)
