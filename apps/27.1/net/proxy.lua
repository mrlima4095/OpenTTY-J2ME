#!/bin/lua


local scope = { PWD = "/home/", USER = java.midlet.username, ROOT = "/", ALIAS = {} }
local username = arg[1] or io.read((os.getuid() == 0 and "/root/" or "/home/") .. ".shprxy")
local function app()
    local ok, conn, i, o = pcall(socket.connect, "socket://opentty.fun:4096")
    if not ok then
        print(arg[0] .. ": " .. tostring(conn))
        os.exit(101)
    end

    local address, port = socket.device(conn)
    local _ = io.read(i)

    io.write(username .. "\n", o)
    local reply = io.read(i)
    if not string.startswith(reply, "Connected. Your ID is ") then
        print("shprxy: " .. string.trim(tostring(reply)))
        pcall(io.close, conn, i, o)
        os.exit(1)
    end

    local id = string.trim(string.sub(reply, 22))

    print("WebProxy ID: " .. id)

    os.setproc("id", id)
    os.setproc("passwd", username)
    os.setproc("name", "web-proxy")

    os.scope(scope)

    local bkp_stdout = io.stdout
    io.setstdout(o)

    pcall(function ()
        while true do
            local cmd = string.trim(io.read(i))

            if cmd ~= "" then
                local _ = pcall(os.execute, cmd)
            else break end
        end
    end)

    io.setstdout(bkp_stdout)

    pcall(io.close, conn, i, o)
    print("WebProxy -> Server disconnected")
    os.exit()
end

if username and username ~= "" then java.run(app, "WebProxy")
else print("shprxy: usage: shprxy [username]") os.exit(2) end
