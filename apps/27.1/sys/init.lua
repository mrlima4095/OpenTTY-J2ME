#!/bin/lua

if arg[1] then
    if string.startswith(arg[1], "--serve=") then
        local program = string.sub(arg[1], string.len("--serve="))
        if program == "" or not program then
            print("/bin/init: missing executable")
            os.exit(1)
        end
        print(os.request(1, "serve", os.join(program)))
    else
        print("init: " .. arg[1] .. ": not found")
    end
end

for k,v in pairs({ ["PATCH"] = "RISC-V Revival", ["VERSION"] = getAppProperty("MIDlet-Version"), ["RELEASE"] = "beta", ["SHELL"] = "/bin/sh", ["PATH"] = "/bin" }) do if os.getenv(k) == nil then os.setenv(k, v) end end
for k,v in pairs({ ["TYPE"] = "platform", ["CONFIG"] = "configuration", ["PROFILE"] = "profiles", ["LOCALE"] = "locale" }) do local cur = os.getenv(k); if cur == nil or cur == "" then os.setenv(k, getAppProperty("/microedition." .. v)) end end

io.mount(io.read("/etc/fstab"))

-- Run /etc/profile at boot when present; /bin/sh-shebang files run as shell
-- scripts and everything else runs as Lua.
if io.read("/etc/profile") ~= "" then
    pcall(io.popen, "/etc/profile")
end

pcall(io.popen, "/bin/xterm", "", false)
