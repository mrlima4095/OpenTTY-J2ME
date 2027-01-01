#!/bin/lua

-- Deliver local mail to /var/mail/<user> in mbox format.
-- Reads the message from FILE or stdin; appends to the recipient's mailbox.

os.setproc("name", "sendmail")

local recipient = nil
local source = nil
local verbose = false
local i = 1

while i <= #arg do
    local a = tostring(arg[i])
    if a == "-v" then
        verbose = true
    elseif a == "-h" or a == "--help" then
        print("Usage: sendmail [-v] <user> [file]")
        os.exit(0)
    elseif not recipient then
        recipient = a
    elseif not source then
        source = a
    else
        print("sendmail: too many arguments")
        os.exit(2)
    end
    i = i + 1
end

if not recipient or os.getuid(recipient) == -1 then
    print("sendmail: usage: sendmail [-v] <user> [file]")
    os.exit(2)
end

local sender = os.scope()["USER"]
if type(sender) ~= "string" then sender = java.midlet.username end
local body = source and (io.read(source) or "") or (io.read() or "")
local path = "/var/mail/" .. recipient
local message = "From " .. sender .. " local\n" .. body .. "\n"
local status = io.write(message, path, "a")

if status ~= 0 then
    print("sendmail: cannot deliver to " .. recipient .. " (status " .. tostring(status) .. ")")
    os.exit(1)
end

if verbose then print("sendmail: delivered to " .. path) end
