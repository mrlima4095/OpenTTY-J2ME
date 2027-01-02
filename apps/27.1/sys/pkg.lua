#!/bin/lua

local version = "1.6.0"
local api = os.getenv("VERSION") or getAppProperty("MIDlet-Version")
local server = io.read("/etc/mirror") or "http://opentty.fun"

local function load_sources()
    local ok, sources = pcall(load, io.read("/etc/sources"))
    if not ok then
        error(":: failed to load sources: " .. tostring(sources))
    end
    return sources.version, sources.mirror
end

local db_version, mirror = load_sources()

os.setproc("name", "pkg")

if arg[1] == "install" then
    if os.getuid() ~= 0 then
        print(":: must be root to install packages")
        os.exit(1)
    end

    local function install_package(pkg_name, report)
        local function note(message)
            print(message)
            if report then report(message) end
        end

        local pkg = mirror[pkg_name]

        if not pkg then
            note(":: package " .. pkg_name .. " not found")
            return false
        end
        if pkg.riscv == true then
            if java.midlet.lite ~= false then
                note(":: package " .. pkg_name .. " requires the OpenTTY RISC-V build")
                return false
            end
        end
        if pkg.canvas == true then
            if java.midlet.lite ~= false or graphics.canvas == nil then
                note(":: package " .. pkg_name .. " requires the OpenTTY Graphics API build")
                return false
            end 
        end
        if pkg.depends then
            for _, dep in ipairs(pkg.depends) do
                local dep_pkg = mirror[dep]
                if not dep_pkg then
                    note(":: dependency " .. dep .. " not found for package " .. pkg_name)
                    return false
                end
                note(":: installing dependency " .. dep)
                local url = server .. "/apps/" .. db_version .. "/" .. dep_pkg.remote

                local ok, stream = pcall(socket.http.rget, url)
                if not ok then
                    note(":: error downloading dependency " .. dep .. ": " .. tostring(stream))
                    return false
                end
                local copied, err = pcall(io.copy, stream, dep_pkg.here)
                if not copied then
                    note(":: error installing dependency " .. dep .. ": " .. tostring(err))
                    return false
                end
                note(":: installed dependency " .. dep)
            end
        end
        note(":: downloading " .. pkg_name .. " from " .. pkg.remote)

        local url = server .. "/apps/" .. db_version .. "/" .. pkg.remote
        local ok, stream = pcall(socket.http.rget, url)
        if not ok then
            note(":: error downloading " .. pkg_name .. ": " .. tostring(stream))
            return false
        end
        local copied, err = pcall(io.copy, stream, pkg.here)
        if not copied then
            note(":: error installing " .. pkg_name .. ": " .. tostring(err))
            return false
        end
        note(":: installed " .. pkg.here)
        return true
    end

    if arg[2] == nil then
        print(":: usage: pkg install <package> [package...]")
        os.exit(2)
    end

    -- Download and install one package at a time, on this same interpreter.
    -- No background threads or LCDUI lists: multi-threaded installs used to
    -- freeze the device.
    for i = 2, #arg do
        install_package(arg[i], nil)
    end
elseif arg[1] == "remove" then
    if os.getuid() ~= 0 then
        print(":: must be root to remove packages")
        os.exit(1)
    end

    for i = 2, #arg do
        local pkg_name = arg[i]
        local pkg = mirror[pkg_name]

        if pkg then
            print(":: removing " .. pkg_name)
            local ok, err = pcall(os.remove, pkg.here)
            if not ok then
                print(":: error removing " .. pkg_name .. ": " .. tostring(err))
            else
                print(":: removed " .. pkg_name)
            end
        else
            print(":: package " .. pkg_name .. " not found")
        end
    end
elseif arg[1] == "download" then
    if arg[2] and arg[3] then
        print(":: downloading " .. arg[2])
        local pkg_name, file = arg[2], os.join(arg[3] or arg[2])
        local pkg = mirror[pkg_name]

        if pkg then
            local url = server .. "/apps/" .. db_version .. "/" .. pkg.remote

            local ok, stream = pcall(socket.http.rget, url)
            if ok then
                ok, err = pcall(io.copy, stream, file)
                if not ok then
                    print(":: error downloading " .. pkg_name .. ": " .. tostring(err))
                else
                    print(":: downloaded " .. pkg_name .. " to " .. file)
                end
            end
        else
            print(":: package " .. pkg_name .. " not found")
        end
    else
        print(":: usage: pkg download <package> <destination>")
        os.exit(2)
    end
elseif arg[1] == "update" then
    if os.getuid() ~= 0 then
        print(":: must be root to update package database")
        os.exit(1)
    end

    local url = server .. "/apps/" .. api .. "/sources.lua"

    local ok, body = pcall(socket.http.get, url)
    if ok then
        ok, err = pcall(io.write, body, "/etc/sources")
        if not ok then
            print(":: error updating package database: " .. tostring(err))
        else
            print(":: package database updated")
        end
    end
elseif arg[1] == "switch" then
    if os.getuid() ~= 0 then
        print(":: must be root to switch package database")
        os.exit(1)
    end
    if arg[2] == nil then
        print(":: usage: pkg switch <version>")
        os.exit(2)
    end

    local url = server .. "/apps/" .. arg[2] .. "/sources.lua"

    local ok, body = pcall(socket.http.get, url)
    if ok then
        ok, err = pcall(io.write, body, "/etc/sources")
        if not ok then
            print(":: error switching package database: " .. tostring(err))
        else
            print(":: package database switched to version " .. arg[2])
        end
    else print(":: error switching package database: " .. tostring(stream)) end
elseif arg[1] == "list" then
    if arg[2] == "--installed" then
        local okcore, core = pcall(require, "libcore")
        local function is_installed(path)
            if okcore and core and core.entries then
                local parent = core.dirname(path)
                local name = core.basename(path)
                local entries = core.entries(parent)
                for i = 1, #entries do
                    if entries[i] == name then return true end
                end
                return core.exists(path)
            end
            return io.read(path) ~= ""
        end

        local installed = {}
        for pkg_name, pkg in pairs(mirror) do
            if pkg.here and is_installed(pkg.here) then
                installed[pkg_name] = pkg
            end
        end

        print(":: installed packages (" .. #installed .. "):")
        for pkg_name, pkg in pairs(installed) do
            print(pkg_name .. " - " .. pkg.description)
        end
    elseif arg[2] == "riscv" then
        local riscv = {}
        for pkg_name, pkg in pairs(mirror) do
            if pkg.riscv then
                riscv[pkg_name] = pkg
            end
        end

        print(":: available packages (" .. #riscv .. "):")
        for pkg_name, pkg in pairs(riscv) do
            print(pkg_name .. " - " .. pkg.description)
        end
    elseif arg[2] == "canvas" then
        local canvas = {}
        for pkg_name, pkg in pairs(mirror) do
            if pkg.canvas then
                canvas[pkg_name] = pkg
            end
        end

        print(":: available packages (" .. #canvas .. "):")
        for pkg_name, pkg in pairs(canvas) do
            print(pkg_name .. " - " .. pkg.description)
        end
    else
        print(":: available packages (" .. #mirror .. "):")
        for pkg_name, pkg in pairs(mirror) do
            print(pkg_name .. " - " .. pkg.description)
        end
    end
elseif arg[1] == "version" then
    print(":: pkg version " .. version)
    print(":: sources for OpenTTY ".. db_version)
else
    print(":: usage: pkg <command> [args]")
    print(":: commands:")
    print("   install <package> [package...] - install packages one at a time")
    print("   remove <package> - remove a package")
    print("   update - update the package database")
    print("   switch <version> - switch to a different package database version")
    print("   list [--installed|riscv|canvas] - list available or installed packages")
    print("   version - show version")
end
