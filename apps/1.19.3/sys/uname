#!/bin/lua

if not arg[1] or arg[1] == "-i" then
    print("OpenTTY")
elseif arg[1] == "-a" then
    print("OpenTTY " .. io.read("/etc/hostname") .. " " .. os.getenv("VERSION") .. " #1 " .. java.midlet.build .. " " .. (java.midlet.lite and os.getenv("PROFILE") or "riscv32"))
elseif arg[1] == "-r" then
    print(os.getenv("VERSION"))
elseif arg[1] == "-v" or arg[1] == "--build" then
    print("#1 " .. java.midlet.build)
elseif arg[1] == "-m" then
    print(java.midlet.lite and os.getenv("PROFILE") or "riscv32")
elseif arg[1] == "-p" then
    print(os.getenv("CONFIG"))
elseif arg[1] == "-n" then
    print(os.getenv("HOSTNAME") or "localhost")
else
    print("uname: invalid option -- \"" .. arg[1] .. "\"")
end