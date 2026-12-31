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

-- Prefer the user's ~/.profile (/root/.profile for root), falling back to
-- the legacy /home/.initrc when no profile is installed.
local user = scope["USER"] or "root"
local profile = "/home/" .. user .. "/.profile"
if os.getuid() == 0 or user == "root" then profile = "/root/.profile" end
local startup = "/home/.initrc"
if io.read(profile) ~= "" then startup = profile end
pcall(io.popen, startup)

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
