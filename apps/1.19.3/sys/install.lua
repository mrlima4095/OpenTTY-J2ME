#!/bin/lua

if arg[1] then
    local root = os.join(arg[1]) .. "/"
    local all = arg[2] == "-a"

    os.mkdir(root)

    local dirs = { "bin/", "boot/", "dev/", "etc/", "home/", "lib/", "mnt/", "root/", "proc/", "tmp/" }
    for _, dir in pairs(dirs) do
        local dir_pwd = root .. dir
        print("- creating directory: " .. dir_pwd)
        print(pcall(os.mkdir, dir_pwd))
    end

    if all then
        for _, file in pairs(io.dirs("/bin/")) do
            local file_pwd = root .. "bin/" .. file
            print("- copying file: " .. file_pwd)
            print(pcall(io.copy, "/bin/" .. file, file_pwd))
        end
        for _, file in pairs(io.dirs("/etc/")) do
            local file_pwd = root .. "etc/" .. file
            print("- copying file: " .. file_pwd)
            print(pcall(io.copy, "/etc/" .. file, file_pwd))
        end
        for _, file in pairs(io.dirs("/lib/")) do
            local file_pwd = root .. "lib/" .. file
            print("- copying file: " .. file_pwd)
            print(pcall(io.copy, "/lib/" .. file, file_pwd))
        end
    else
        print(pcall(io.copy, "/bin/cp", root .. "bin/cp"))
        print(pcall(io.copy, "/bin/curl", root .. "bin/curl"))
        print(pcall(io.copy, "/bin/init", root .. "bin/init"))
        print(pcall(io.copy, "/bin/kill", root .. "bin/kill"))
        print(pcall(io.copy, "/bin/lua", root .. "bin/lua"))
        print(pcall(io.copy, "/bin/mkdir", root .. "bin/mkdir"))
        print(pcall(io.copy, "/bin/nano", root .. "bin/nano"))
        print(pcall(io.copy, "/bin/pkg", root .. "bin/pkg"))
        print(pcall(io.copy, "/bin/rm", root .. "bin/rm"))
        print(pcall(io.copy, "/bin/sh", root .. "bin/sh"))
        print(pcall(io.copy, "/bin/touch", root .. "bin/touch"))
        print(pcall(io.copy, "/bin/xterm", root .. "bin/xterm"))
        print(pcall(io.copy, "/bin/yang", root .. "bin/yang"))

        print(pcall(io.copy, "/etc/fstab", root .. "etc/fstab"))
        print(pcall(io.copy, "/etc/motd", root .. "etc/motd"))
        print(pcall(io.copy, "/etc/os-release", root .. "etc/os-release"))
        print(pcall(io.copy, "/etc/sources", root .. "etc/sources"))

        print(pcall(io.copy, "/lib/math.lua", root .. "lib/math.lua"))
        print(pcall(io.copy, "/lib/libcore.lua", root .. "lib/libcore.so"))
        print("- files copied!")
    end

    local previous = graphics.getCurrent()

    local box, mirrors = graphics.new("edit", "Device Name", string.trim(io.read("/etc/hostname") or ""), { length = 32, mode = "any" }), graphics.new("list", "Set mirrors", "implicit")
    local save, cancel = graphics.new("command", { label = "Save", type = "ok", priority = 1 }), graphics.new("command", { label = "Back", type = "screen", priority = 2 })
    local select, back = graphics.new("command", { label = "Select", type = "ok", priority = 1 }), graphics.new("command", { label = "Back", type = "screen", priority = 2 })

    graphics.addCommand(box, save)
    graphics.addCommand(box, cancel)

    graphics.append(mirrors, "opentty.fun [default]")
    graphics.append(mirrors, "github.com [direct - requires TLS support]")
    graphics.addCommand(mirrors, select)
    graphics.addCommand(mirrors, back)

    local function chooseMirror(choice)
        local url = "https://raw.githubusercontent.com/mrlima4095/OpenTTY-J2ME/refs/heads/main"
        if choice == "opentty.fun [default]" then url = "http://opentty.fun" end

        io.write(url, root .. "etc/mirror")

        graphics.display(graphics.new("alert", "Setup", "Installation finished."), previous)
        os.exit()
    end

    graphics.handler(box, {
        [save] = function(value)
            local name = string.trim(value or graphics.GetText(box))
            if name == "" then
                graphics.display(graphics.new("alert", "Device Name", "A device name is required."))
            else
                io.write(name, root .. "etc/hostname")

                graphics.display(mirrors)
            end
        end,
        [cancel] = function() graphics.display(previous) end
    })
    graphics.handler(mirrors,{
        [select] = chooseMirror,
        [graphics.fire] = chooseMirror,
        [back] = function() graphics.display(box) end
    })

    graphics.display(box)
else
    print("install: usage: install [path]")
end
