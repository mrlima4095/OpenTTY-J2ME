#!/bin/lua

os.setproc("name", "docker")

local HELP = [[
OpenTTY Docker - J2ME Container Runtime

Usage: docker <command> [options]

Commands:
  pull <image>         Download image descriptor and install packages
  start <id|image>     Start a container without opening xterm
  connect <image>      Start a container and open xterm inside it
  exec <id|image> <cmd> Execute a command in a running container
  ps                   List running containers
  stop <id|image>      Stop a running container
  kill <id|image>      Force kill a container
  rm <id|image>        Remove a stopped container
  images               List pulled images
  logs <id|image>      Show container logs
  login <user> <pass>  Authenticate as root
  help                 Show this help

Image descriptors are fetched from the mirror (/apps/docker/<image>.lua).
Pulled images are installed under /var/docker/<image>/.
]]

local server = io.read("/etc/mirror")
if not server or server == "" then server = "http://opentty.fun" end
local PULL_DIR = "/var/docker/images/"
local ROOT_DIR = "/var/docker/"

local function pad(s, width)
    s = tostring(s or "")
    if #s >= width then return string.sub(s, 1, width) end
    local out = s
    for i = 1, width - #s do out = out .. " " end
    return out
end

local function sep(n)
    local out = ""
    for i = 1, n do out = out .. "-" end
    return out
end

local function mkdirp(path)
    if not path or path == "" then return end
    local cur = ""
    local i = 1
    while i <= #path do
        local c = string.sub(path, i, i)
        cur = cur .. c
        if c == "/" and #cur > 1 then pcall(os.mkdir, cur) end
        i = i + 1
    end
    pcall(os.mkdir, path)
end

local function parent(path)
    if not path then return nil end
    local i = #path
    while i > 1 do
        if string.sub(path, i, i) == "/" then return string.sub(path, 1, i) end
        i = i - 1
    end
    return nil
end

local function read_local(name)
    local paths = { PULL_DIR .. name .. ".lua", "/home/" .. name .. ".lua", "/home/" .. name, name }
    for _, p in pairs(paths) do
        local c = io.read(p)
        if c and c ~= "" then return c, p end
    end
    return nil, nil
end

local function eval_lua(content)
    local ok, res = pcall(load, content)
    if not ok then return nil end
    if type(res) == "table" then return res end
    if type(res) == "function" then
        local ok2, val = pcall(res)
        if ok2 and type(val) == "table" then return val end
    end
    return nil
end

local function valid_image_content(content)
    return eval_lua(content) ~= nil
end

local function load_image(name)
    local content, path = read_local(name)
    if not content then return nil, nil, "image not found" end
    local val = eval_lua(content)
    if type(val) ~= "table" then return nil, nil, "invalid image format" end
    return val, path, nil
end

local function save_image(name, content)
    mkdirp(PULL_DIR)
    io.write(content, PULL_DIR .. name .. ".lua")
end

local function bad_image_body(body)
    if not body or body == "" then return true end
    if string.find(body, "File '") == 1 then return true end
    if string.find(body, "Invalid API") == 1 then return true end
    local head = string.lower(string.sub(body, 1, 200))
    if string.find(head, "<html") or string.find(head, "<!doctype") then return true end
    if string.find(head, "404 not found") then return true end
    if string.find(head, "not found") and #body < 256 then return true end
    return false
end

local function fetch_image(name)
    local content, path = read_local(name)
    if content then
        if valid_image_content(content) then return content, path, nil end
        -- stale/bad cached copy (e.g. old 404 page saved as image)
        if path and string.startswith(path, PULL_DIR) then pcall(os.remove, path) end
        content, path = nil, nil
    end

    local names = { name }
    if not string.startswith(name, "opentty-") then table.insert(names, "opentty-" .. name) end

    for i = 1, #names do
        local n = names[i]
        local url = server .. "/apps/docker/" .. n .. ".lua"
        local ok, body = pcall(socket.http.get, url)
        if ok and not bad_image_body(body) and valid_image_content(body) then
            save_image(name, body)
            return body, PULL_DIR .. name .. ".lua", nil
        end
    end

    return nil, nil, "image not found: " .. name .. " (mirror " .. server .. "/apps/docker/)"
end

local function parse_sources_text(text)
    return eval_lua(text)
end

local function fetch_sources(version)
    if not version or version == "" then return nil end
    local url = server .. "/apps/" .. version .. "/sources.lua"
    local ok, body = pcall(socket.http.get, url)
    if not ok or bad_image_body(body) then return nil end
    local parsed = parse_sources_text(body)
    if type(parsed) ~= "table" or type(parsed.mirror) ~= "table" then return nil end
    return body, parsed
end

local function install_package(pkg_name, mirror, db_version, root, report)
    local function note(msg) print(msg) if report then report(msg) end end
    local pkg = mirror[pkg_name]
    if not pkg then note(":: package " .. pkg_name .. " not found") return false end
    if pkg.depends then
        for _, dep in ipairs(pkg.depends) do
            if not install_package(dep, mirror, db_version, root, report) then return false end
        end
    end
    local dest = root .. string.sub(pkg.here, 2)
    local dir = parent(dest)
    if dir then mkdirp(dir) end
    note(":: downloading " .. pkg_name)
    local url = server .. "/apps/" .. db_version .. "/" .. pkg.remote
    local ok, stream = pcall(socket.http.rget, url)
    if not ok then
        note(":: error downloading " .. pkg_name .. ": " .. tostring(stream))
        return false
    end
    local copied, err = pcall(io.copy, stream, dest)
    if type(stream) == "userdata" then pcall(io.close, stream) end
    if not copied then
        note(":: error installing " .. pkg_name .. ": " .. tostring(err))
        return false
    end
    note(":: installed " .. dest)
    return true
end

local function image_root(name)
    return ROOT_DIR .. name .. "/"
end

local function is_pulled(name)
    local r = io.read(image_root(name) .. "bin/xterm")
    if r and r ~= "" then return true end
    local r2 = io.read(image_root(name) .. "bin/init")
    return r2 and r2 ~= ""
end

local function gen_id()
    local chars = "abcdef0123456789"
    local id = ""
    for i = 1, 8 do
        local r = math.random(1, #chars)
        id = id .. string.sub(chars, r, r)
    end
    return id
end

local function ensure_server()
    local daemon = os.getpid("conteinerd")
    if not daemon then
        os.request(1, "serve", os.join(arg[0]))
        daemon = os.getpid("conteinerd")
        if not daemon then
            print("docker: failed to start container daemon")
            os.exit(1)
        end
    end
    return daemon
end

local function image_env(name)
    local env = {}
    local meta = nil
    local meta_raw = io.read(image_root(name) .. "etc/docker-image.lua")
    if meta_raw and meta_raw ~= "" then
        local ok, v = pcall(load, meta_raw)
        if ok and type(v) == "table" then meta = v end
        if not meta and ok and type(v) == "function" then
            local ok2, vv = pcall(v)
            if ok2 and type(vv) == "table" then meta = vv end
        end
    end
    if not meta then
        local img = load_image(name)
        if type(img) == "table" then meta = img end
    end
    if type(meta) == "table" then
        if type(meta.env) == "table" then
            for k, v in pairs(meta.env) do env[tostring(k)] = tostring(v) end
        end
        if env["VERSION"] == nil and meta.version ~= nil then env["VERSION"] = tostring(meta.version) end
        if env["PATCH"] == nil and meta.patch ~= nil then env["PATCH"] = tostring(meta.patch) end
        if env["RELEASE"] == nil and meta.release ~= nil then env["RELEASE"] = tostring(meta.release) end
    end
    return env
end

local function request_error(result)
    if type(result) == "string" then
        print(result)
        os.exit(1)
    end
end

if arg[1] == "pull" then
    if not arg[2] then
        print("docker: usage: docker pull <image>")
        os.exit(2)
    end
    local name = arg[2]
    print(":: pulling " .. name)
    local content, path, err = fetch_image(name)
    if not content then print("docker: " .. tostring(err)) os.exit(1) end
    local img = eval_lua(content)
    if type(img) ~= "table" then print("docker: invalid image: " .. name) os.exit(2) end

    -- Fetch the canonical sources.lua for this image's version so pkg works
    -- immediately inside the container (including pkg update/install).
    local sources_version = img.sources_version or img.version or "27.1"
    local sources_body, sources = fetch_sources(sources_version)
    if not sources then
        if type(img.sources) == "string" then
            sources_body = img.sources
            sources = parse_sources_text(img.sources)
        elseif type(img.sources) == "table" then
            sources = img.sources
        end
    end
    if not sources then
        -- fallback to local /etc/sources
        sources_body = io.read("/etc/sources")
        sources = eval_lua(sources_body or "")
    end
    if not sources or type(sources.mirror) ~= "table" then
        print("docker: image has no sources")
        os.exit(2)
    end

    local root = image_root(name)
    mkdirp(root)
    mkdirp(root .. "home/")
    mkdirp(root .. "bin/")
    mkdirp(root .. "etc/")
    mkdirp(root .. "lib/")
    mkdirp(root .. "tmp/")

    local db_version = img.sources_version or sources.version or sources_version

    -- default image config
    io.write(name, root .. "etc/hostname")
    if sources_body and sources_body ~= "" then
        io.write(sources_body, root .. "etc/sources")
    elseif not io.read(root .. "etc/sources") then
        local local_sources = io.read("/etc/sources")
        if local_sources and local_sources ~= "" then io.write(local_sources, root .. "etc/sources") end
    end
    -- Persist image metadata/env so the container daemon can apply it.
    local function q(s)
        s = tostring(s or "")
        local out = ""
        local i = 1
        while i <= #s do
            local c = string.sub(s, i, i)
            if c == "\\" then out = out .. "\\\\"
            elseif c == "\"" then out = out .. "\\\""
            elseif c == "\n" then out = out .. "\\n"
            else out = out .. c end
            i = i + 1
        end
        return "\"" .. out .. "\""
    end
    local img_env = {}
    if type(img.env) == "table" then
        for k, v in pairs(img.env) do img_env[k] = tostring(v) end
    end
    if img_env["VERSION"] == nil and img.version ~= nil then img_env["VERSION"] = tostring(img.version) end
    if img_env["PATCH"] == nil and img.patch ~= nil then img_env["PATCH"] = tostring(img.patch) end
    if img_env["RELEASE"] == nil and img.release ~= nil then img_env["RELEASE"] = tostring(img.release) end
    local meta = "return {\n"
    meta = meta .. "    name = " .. q(img.name or name) .. ",\n"
    meta = meta .. "    version = " .. q(img.version or "") .. ",\n"
    meta = meta .. "    env = {\n"
    for k, v in pairs(img_env) do
        meta = meta .. "        [" .. q(k) .. "] = " .. q(v) .. ",\n"
    end
    meta = meta .. "    }\n}\n"
    io.write(meta, root .. "etc/docker-image.lua")

    local osr = "PRETTY_NAME=\"OpenTTY " .. tostring(img_env["VERSION"] or img.version or "") .. " (" .. tostring(img_env["PATCH"] or img.patch or "") .. ")\"\n"
    osr = osr .. "NAME=\"OpenTTY\"\n"
    osr = osr .. "VERSION_ID=\"" .. tostring(img_env["VERSION"] or img.version or "") .. "\"\n"
    osr = osr .. "VERSION=\"" .. tostring(img_env["VERSION"] or img.version or "") .. " (" .. tostring(img_env["PATCH"] or img.patch or "") .. ")\"\n"
    osr = osr .. "VERSION_CODENAME=\"" .. tostring(img_env["PATCH"] or img.patch or "") .. "\"\n"
    osr = osr .. "IMAGE_ID=\"" .. tostring(img.name or name) .. "\"\n"
    osr = osr .. "HOME_URL=\"http://opentty.fun/\"\n"
    io.write(osr, root .. "etc/os-release")
    if not io.read(root .. "etc/motd") then
        io.write("Welcome to OpenTTY $VERSION ($PATCH)\n", root .. "etc/motd")
    end

    local pkgs = img.packages or {}
    local has_pkg = false
    for _, pkg in ipairs(pkgs) do if pkg == "pkg" then has_pkg = true break end end
    if not has_pkg and sources and sources.mirror and sources.mirror["pkg"] then
        table.insert(pkgs, 1, "pkg")
    end

    local ok_all = true
    for _, pkg in ipairs(pkgs) do
        if not install_package(pkg, sources.mirror, db_version, root, nil) then
            ok_all = false
        end
    end

    if ok_all then
        print(":: image " .. name .. " ready at " .. root)
    else
        print(":: image " .. name .. " pulled with errors")
        os.exit(1)
    end

elseif arg[1] == "connect" then
    if not arg[2] then
        print("docker: usage: docker connect <image>")
        os.exit(2)
    end
    local name = arg[2]
    if not is_pulled(name) then
        print("docker: image not pulled, running pull...")
        os.execute("docker pull " .. name)
        if not is_pulled(name) then
            print("docker: " .. name .. ": image not ready")
            os.exit(1)
        end
    end

    local daemon = ensure_server()
    local id = gen_id()
    local root = image_root(name)
    local result = os.request(daemon, "create", { id = id, name = name, root = root, env = image_env(name) })
    request_error(result)
    if result == false or result == nil then
        print("docker: failed to register container")
        os.exit(1)
    end
    local started = os.request(daemon, "start", { id = id, xterm = true })
    request_error(started)
    if started == false or started == nil then
        print("docker: failed to start container " .. id)
        os.exit(1)
    end
    print("docker: connected to " .. name .. " (" .. id .. ")")

elseif arg[1] == "start" then
    if not arg[2] then
        print("docker: usage: docker start <id|image>")
        os.exit(2)
    end
    local target = arg[2]
    local daemon = ensure_server()
    local existing = os.request(daemon, "ps", {})
    local known = false
    local known_name = target
    if type(existing) == "table" then
        for _, c in pairs(existing) do
            if c.id == target or c.name == target or string.startswith(c.id, target) then
                known = true
                known_name = c.name or target
                break
            end
        end
    end
    if not known and not is_pulled(target) then
        print("docker: image not pulled, running pull...")
        os.execute("docker pull " .. target)
        if not is_pulled(target) then
            print("docker: " .. target .. ": image not ready")
            os.exit(1)
        end
    end
    local payload = { id = target }
    if not known then
        payload.name = target
        payload.root = image_root(target)
        payload.env = image_env(target)
    else
        local env = image_env(known_name)
        if next(env) ~= nil then payload.env = env end
    end
    local result = os.request(daemon, "start", payload)
    request_error(result)
    if result == false or result == nil then
        print("docker: failed to start container " .. target)
        os.exit(1)
    end
    print("docker: started " .. target)

elseif arg[1] == "images" then
    print(pad("NAME", 24) .. " " .. pad("VERSION", 10) .. " " .. pad("STATUS", 10))
    print(sep(48))
    local seen = {}
    local list = io.dirs(PULL_DIR)
    if list then
        for _, f in pairs(list) do
            if type(f) == "string" and string.endswith(f, ".lua") and not string.startswith(f, ".") then
                local name = string.sub(f, 1, #f - 4)
                if name ~= "" and not seen[name] then
                    local img = load_image(name)
                    if img then
                        local status = is_pulled(name) and "pulled" or "available"
                        local ver = img.version or "-"
                        print(pad(name, 24) .. " " .. pad(ver, 10) .. " " .. pad(status, 10))
                        seen[name] = true
                    end
                end
            end
        end
    end
    if not next(seen) then print("No pulled images. Use: docker pull <image>") end

elseif arg[1] == "exec" then
    if not arg[2] or not arg[3] then
        print("docker: usage: docker exec <id|image> <command>")
        os.exit(2)
    end
    local daemon = ensure_server()
    -- arg[0] is the program name, so arg is not an array-like table here.
    local cmd = ""
    for i = 3, #arg do
        if i > 3 then cmd = cmd .. " " end
        cmd = cmd .. tostring(arg[i])
    end
    local result = os.request(daemon, "exec", { id = arg[2], cmd = cmd })
    if result == nil or result == false then
        print("docker: " .. arg[2] .. ": container not found or not running")
        os.exit(1)
    end
    print(tostring(result))

elseif arg[1] == "ps" then
    local daemon = ensure_server()
    local containers = os.request(daemon, "ps", {})
    if type(containers) == "table" then
        local count = 0
        print(pad("ID", 10) .. " " .. pad("NAME", 20) .. " " .. pad("STATUS", 10) .. " " .. pad("ROOT", 24))
        print(sep(68))
        for _, c in pairs(containers) do
            print(pad(c.id, 10) .. " " .. pad(c.name, 20) .. " " .. pad(c.status, 10) .. " " .. pad(c.root, 24))
            count = count + 1
        end
        if count == 0 then print("No running containers.") end
    else
        print("No running containers.")
    end

elseif arg[1] == "stop" then
    if not arg[2] then print("docker: usage: docker stop <id>") os.exit(2) end
    local daemon = ensure_server()
    local result = os.request(daemon, "stop", { id = arg[2] })
    request_error(result)
    if result then print("docker: container " .. arg[2] .. " stopped") else print("docker: " .. arg[2] .. ": container not found or not running") os.exit(1) end

elseif arg[1] == "kill" then
    if not arg[2] then print("docker: usage: docker kill <id>") os.exit(2) end
    local daemon = ensure_server()
    local result = os.request(daemon, "kill", { id = arg[2] })
    request_error(result)
    if result then print("docker: container " .. arg[2] .. " killed") else print("docker: " .. arg[2] .. ": container not found") os.exit(1) end

elseif arg[1] == "rm" then
    if not arg[2] then print("docker: usage: docker rm <id>") os.exit(2) end
    local daemon = ensure_server()
    local result = os.request(daemon, "remove", { id = arg[2] })
    request_error(result)
    if result then print("docker: container " .. arg[2] .. " removed") else print("docker: " .. arg[2] .. ": container not found or still running") os.exit(1) end

elseif arg[1] == "logs" then
    if not arg[2] then print("docker: usage: docker logs <id>") os.exit(2) end
    local daemon = ensure_server()
    local result = os.request(daemon, "logs", { id = arg[2] })
    if result then print(tostring(result)) else print("docker: " .. arg[2] .. ": container not found") os.exit(1) end

elseif arg[1] == "login" then
    if not arg[2] or not arg[3] then print("docker: usage: docker login <user> <password>") os.exit(2) end
    local status = os.su(arg[2], arg[3])
    if status == 0 then print("docker: logged in as " .. arg[2]) else print("docker: login failed for " .. arg[2]) os.exit(13) end

elseif arg[1] == "run" then
    -- Backward compat: run == pull + connect
    if not arg[2] then print("docker: usage: docker run <image>") os.exit(2) end
    os.execute("docker pull " .. arg[2])
    os.execute("docker connect " .. arg[2])

elseif arg[1] == "help" or arg[1] == "--help" or arg[1] == nil then
    print(HELP)

elseif arg[1] == "--deamon" or arg[1] == "--daemon" then
    os.setproc("name", "conteinerd")
    os.setproc(false)

    local db = {}
    local logs = {}

    -- Derive each container's environment from a snapshot of the daemon's base
    -- env, so exec/connect in one container never leaks variables into another.
    local base_env = {}
    do
        local cur = os.scope().ENV
        if type(cur) == "table" then
            for k, v in pairs(cur) do base_env[k] = v end
        end
    end

    local function container_scope(c)
        local s = os.scope()
        local env = {}
        for k, v in pairs(base_env) do env[k] = v end
        env.USER = "root"
        env.HOME = "/home"
        env.PWD = "/home/"
        env.HOSTNAME = c.name
        env.CONTAINER = c.id
        env.IMAGE = c.name
        env.SHELL = "/bin/sh"
        env.TERM = "vt100"
        local locked = { USER = true, HOME = true, PWD = true, HOSTNAME = true, CONTAINER = true, IMAGE = true, TERM = true }
        if type(c.env) == "table" then
            for k, v in pairs(c.env) do
                k = tostring(k)
                if not locked[k] then env[k] = tostring(v) end
            end
        end
        s["ENV"] = env
        s["ROOT"] = c.root
        s["PWD"] = "/home/"
        s["USER"] = "root"
        s["HOSTNAME"] = c.name
        if type(s["ALIAS"]) ~= "table" then s["ALIAS"] = {} end
        s["_UID"] = "0"
        return s
    end

    local function get_container(id)
        if db[id] then return db[id] end
        for _, c in pairs(db) do
            if c.id == id or c.name == id or string.startswith(c.id, id) then
                return c
            end
        end
        return nil
    end

    return function(payload, args, scope, pid, uid)
        if payload == "create" then
            local data = args or {}
            local id = data.id or ""
            local name = data.name or id
            local root = data.root or ("/var/docker/" .. name .. "/")
            if db[id] then
                if type(data.env) == "table" then db[id].env = data.env end
                if data.root then db[id].root = data.root end
                return true
            end
            db[id] = {
                id = id,
                name = name,
                status = "created",
                root = root,
                pid = nil,
                env = data.env,
            }
            logs[id] = {}
            return true

        elseif payload == "start" then
            local data = args or {}
            local c = get_container(data.id)
            if not c and data.name then
                local id = gen_id()
                c = { id = id, name = data.name, status = "created", root = data.root or ("/var/docker/" .. data.name .. "/"), env = data.env }
                db[id] = c
                logs[id] = {}
            end
            if not c then return "docker: container not found" end
            if type(data.env) == "table" then c.env = data.env end
            if data.root then c.root = data.root end
            if c.status == "running" then return "docker: container already running" end
            c.status = "running"

            if data.xterm == true then
                -- java.run shares this Lua process/PID with conteinerd, so do not
                -- call os.setproc("name", ...) here: it would rename conteinerd and
                -- hide it from os.getpid("conteinerd") / docker ps.
                local function run_container()
                    container_scope(c)
                    local ok, msg = pcall(io.popen, "/bin/xterm", "", true)
                    if not ok then
                        table.insert(logs[c.id] or {}, "xterm error: " .. tostring(msg))
                        c.status = "stopped"
                    end
                    -- xterm returns after showing the UI; keep container registered
                    -- as running until stop/kill/rm is requested.
                end
                java.run(run_container, "docker:" .. c.id)
            end
            return true

        elseif payload == "exec" then
            local c = get_container(args.id)
            if not c or c.status ~= "running" then return nil end
            container_scope(c)
            local outfile = "/tmp/docker-exec-" .. c.id .. ".out"
            local ok, err = pcall(os.execute, tostring(args.cmd) .. " > " .. outfile)
            local output = io.read(outfile) or ""
            pcall(os.remove, outfile)
            if not ok then return "docker: exec failed: " .. tostring(err) end
            return output

        elseif payload == "ps" then
            local list = {}
            for _, c in pairs(db) do
                table.insert(list, { id = c.id, name = c.name, status = c.status, root = c.root })
            end
            return list

        elseif payload == "stop" then
            local c = get_container(args.id)
            if not c then return false end
            if c.status ~= "running" then return false end
            c.status = "stopped"
            return true

        elseif payload == "kill" then
            local c = get_container(args.id)
            if not c then return false end
            c.status = "stopped"
            return true

        elseif payload == "remove" then
            local c = get_container(args.id)
            if not c then return false end
            if c.status == "running" then return false end
            db[c.id] = nil
            logs[c.id] = nil
            return true

        elseif payload == "logs" then
            local c = get_container(args.id)
            if not c then return nil end
            local out = logs[c.id] or {}
            local text = ""
            for _, line in pairs(out) do text = text .. tostring(line) .. "\n" end
            return text
        end

        return nil
    end

else
    print("docker: '" .. tostring(arg[1]) .. "' is not a docker command")
    print("Run 'docker help' for usage.")
    os.exit(2)
end
