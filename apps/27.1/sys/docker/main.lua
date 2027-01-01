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
  pkg <id|name> <cmd>  Run pkg in a container (fallback when it has no pkg)
  ps                   List running containers
  stop <id|image>      Stop a running container
  kill <id|image>      Force kill a container
  rm <id|image>        Remove a stopped container
  images               List pulled images
  logs <id|image>      Show container logs
  login <user> <pass>  Authenticate as root
  help                 Show this help

Image descriptors are fetched from the mirror (/apps/docker/<image>.lua).
Pulled images are installed under /var/docker/<image>/. Images with a legacy
filesystem keep their original layout (no invented /bin, /etc or /lib), and
images without a Lua xterm only report that they are ready.

docker pkg <id|name> <command> [args]
  Commands: install <pkg...>, remove <pkg...>, download <pkg> [dest],
            update, switch <version>, list [riscv|canvas], version
  Uses the container's /bin/pkg when present; otherwise acts as that
  version's pkg using /etc/sources from the container, or the embedded
  sources.lua from the image descriptor (/var/docker/images/<image>.lua).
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

-- Legacy images use the old filesystem layout (/java/..., /home/..., /scripts/...)
-- and do not have a root /etc. Their pull marker lives at the container root.
local function is_legacy_root(name, root)
    local marker = io.read(root .. "docker-image.lua")
    if marker and marker ~= "" then return true end
    local img = load_image(name)
    return type(img) == "table" and img.layout == "legacy"
end

local function image_xterm(root, name)
    local img = load_image(name)
    if type(img) ~= "table" then
        img = eval_lua(io.read(root .. "etc/docker-image.lua") or io.read(root .. "docker-image.lua") or "")
    end
    local path = "/bin/xterm"
    if type(img) == "table" and type(img.xterm) == "string" and img.xterm ~= "" then
        path = img.xterm
    end
    local full = root .. string.sub(path, 2)
    local content = io.read(full)
    if content and content ~= "" then return path end
    return nil
end

local function is_pulled(name)
    local root = image_root(name)
    local r = io.read(root .. "etc/docker-image.lua")
    if r and r ~= "" then return true end
    local legacy = io.read(root .. "docker-image.lua")
    if legacy and legacy ~= "" then return true end
    local r2 = io.read(root .. "bin/xterm")
    if r2 and r2 ~= "" then return true end
    local r3 = io.read(root .. "bin/init")
    return r3 and r3 ~= ""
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
    local root = image_root(name)
    local meta_raw = io.read(root .. "etc/docker-image.lua") or io.read(root .. "docker-image.lua")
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

local function join_args(from)
    local out = ""
    for i = from, #arg do
        if i > from then out = out .. " " end
        out = out .. tostring(arg[i])
    end
    return out
end

local function find_container(target)
    local daemon = ensure_server()
    local existing = os.request(daemon, "ps", {})
    if type(existing) == "table" then
        for _, c in pairs(existing) do
            if c.id == target or c.name == target then return c end
        end
        for _, c in pairs(existing) do
            if string.startswith(c.id, target) then return c end
        end
    end
    return nil
end

local function with_container_scope(c, fn)
    local s = os.scope()
    local env = {}
    local cur = s["ENV"]
    if type(cur) == "table" then
        for k, v in pairs(cur) do env[k] = v end
    end
    env.USER = "root"
    env.HOME = "/home"
    env.PWD = "/home/"
    env.HOSTNAME = c.name
    env.CONTAINER = c.id
    env.IMAGE = c.name
    env.SHELL = "/bin/sh"
    env.TERM = "vt100"
    local locked = { USER = true, HOME = true, PWD = true, HOSTNAME = true, CONTAINER = true, IMAGE = true, TERM = true }
    local meta_raw = io.read(c.root .. "etc/docker-image.lua") or io.read(c.root .. "docker-image.lua") or ""
    local meta = eval_lua(meta_raw)
    if type(meta) == "table" and type(meta.env) == "table" then
        for k, v in pairs(meta.env) do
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
    return fn()
end

local function container_meta(root, name)
    local meta_raw = io.read(root .. "etc/docker-image.lua") or io.read(root .. "docker-image.lua") or ""
    local meta = eval_lua(meta_raw)
    if type(meta) == "table" then return meta end
    local img = load_image(name)
    if type(img) == "table" then return img end
    return {}
end

-- Sources for a container's pkg: /etc/sources inside the container first,
-- otherwise the embedded sources.lua in the image descriptor (.lua), and
-- finally /apps/<version>/sources.lua from the mirror.
local function container_sources(c, root, name)
    local meta = container_meta(root, name)
    local candidate = name
    if c and c.name then candidate = c.name end
    local image_name = candidate
    if type(meta.name) == "string" and meta.name ~= "" then image_name = meta.name end
    local img, img_path = load_image(candidate)
    if img == nil and image_name ~= candidate then img, img_path = load_image(image_name) end

    local raw = io.read(root .. "etc/sources")
    local sources = nil
    local from = root .. "etc/sources"
    if raw and raw ~= "" then
        sources = parse_sources_text(raw)
    else
        local embedded = nil
        if type(img) == "table" then embedded = img.sources end
        if embedded == nil then embedded = meta.sources end
        from = img_path or (root .. "etc/docker-image.lua")
        if type(embedded) == "string" and embedded ~= "" then
            sources = parse_sources_text(embedded)
        elseif type(embedded) == "table" then
            sources = embedded
        end
        if not sources then
            local menv = meta.env
            local ver = nil
            if type(menv) == "table" and menv.VERSION then ver = menv.VERSION end
            if not ver then ver = meta.sources_version or meta.version end
            if ver then
                local ok, body = pcall(socket.http.get, server .. "/apps/" .. tostring(ver) .. "/sources.lua")
                if ok and not bad_image_body(body) then
                    sources = parse_sources_text(body)
                    from = server .. "/apps/" .. tostring(ver) .. "/sources.lua"
                end
            end
        end
    end
    if not sources or type(sources.mirror) ~= "table" then
        return nil, nil, from, img
    end
    local menv = meta.env
    local db_version = nil
    if type(menv) == "table" and menv.VERSION then db_version = menv.VERSION end
    if not db_version then db_version = meta.sources_version or meta.version or sources.version end
    return sources, db_version, from, img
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

    local sources = nil
    if type(img.sources) == "string" then sources = parse_sources_text(img.sources) end
    if not sources and type(img.sources) == "table" then sources = img.sources end
    if not sources then
        -- fallback to local /etc/sources
        sources = eval_lua(io.read("/etc/sources") or "")
    end
    if not sources or type(sources.mirror) ~= "table" then
        print("docker: image has no sources")
        os.exit(2)
    end

    local root = image_root(name)
    local legacy = img.layout == "legacy"
    mkdirp(root)
    mkdirp(root .. "home/")
    mkdirp(root .. "tmp/")
    if not legacy then
        mkdirp(root .. "bin/")
        mkdirp(root .. "etc/")
        mkdirp(root .. "lib/")
    end

    local db_version = img.sources_version or img.version or sources.version
    if not db_version then
        print("docker: image has no version")
        os.exit(2)
    end

    -- Legacy images keep their original filesystem layout: only package here
    -- paths create directories, and no root /etc is injected.
    if not legacy then
        io.write(name, root .. "etc/hostname")
        if type(img.sources) == "string" and img.sources ~= "" then
            io.write(img.sources, root .. "etc/sources")
        end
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
    if img.layout then meta = meta .. "    layout = " .. q(img.layout) .. ",\n" end
    if img.xterm then meta = meta .. "    xterm = " .. q(img.xterm) .. ",\n" end
    meta = meta .. "    env = {\n"
    for k, v in pairs(img_env) do
        meta = meta .. "        [" .. q(k) .. "] = " .. q(v) .. ",\n"
    end
    meta = meta .. "    }\n}\n"
    io.write(meta, legacy and (root .. "docker-image.lua") or (root .. "etc/docker-image.lua"))

    if not legacy then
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
    local xterm_path = image_xterm(root, name)
    local start_args = { id = id, xterm = xterm_path ~= nil }
    if xterm_path then start_args.xterm_path = xterm_path end
    local started = os.request(daemon, "start", start_args)
    request_error(started)
    if started == false or started == nil then
        print("docker: failed to start container " .. id)
        os.exit(1)
    end
    if xterm_path then
        print("docker: connected to " .. name .. " (" .. id .. ")")
    else
        print(":: image " .. name .. " ready at " .. root .. " (no Lua xterm in this version; use docker exec " .. id .. " <cmd>)")
    end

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

elseif arg[1] == "pkg" then
    local PKG_USAGE = [[docker: usage: docker pkg <id|name> <command> [args]
  install <pkg...>       install packages from this container's sources
  remove <pkg...>        remove packages
  download <pkg> [dest]  download a package payload
  update                 refresh /etc/sources for this container's version
  switch <version>       switch this container's sources to <version>
  list [riscv|canvas]    list packages
  version                show pkg and sources version]]

    if not arg[2] or not arg[3] then
        print(PKG_USAGE)
        os.exit(2)
    end

    local target = arg[2]
    local c = find_container(target)
    local name, root
    if c then
        name = c.name or target
        root = c.root
    else
        name = target
        root = image_root(target)
        if not is_pulled(target) and not load_image(target) then
            print("docker: " .. target .. ": container or image not found")
            os.exit(1)
        end
    end

    local own_pkg = io.read(root .. "bin/pkg")
    if own_pkg and own_pkg ~= "" then
        local rest = join_args(3)
        if c and c.status == "running" then
            local result = os.request(ensure_server(), "exec", { id = c.id, cmd = "pkg " .. rest })
            if result == nil or result == false then
                print("docker: " .. target .. ": container not found or not running")
                os.exit(1)
            end
            print(tostring(result))
        else
            with_container_scope({ id = c and c.id or target, name = name, root = root },
                function() os.execute("pkg " .. rest) end)
        end
    else
        -- The container has no pkg of its own: act as the pkg of its version.
        local sources, db_version, from = container_sources(
            { id = c and c.id or target, name = name, root = root }, root, name)
        if not sources then
            print("docker: " .. target .. ": no sources found (container /etc/sources or image " .. name .. ".lua)")
            os.exit(2)
        end
        if not db_version then
            print("docker: " .. target .. ": sources have no version")
            os.exit(2)
        end
        local mirror = sources.mirror
        local cmd = arg[3]

        if cmd == "install" then
            if #arg < 4 then
                print(":: usage: docker pkg " .. target .. " install <package> [package...]")
                os.exit(2)
            end
            for i = 4, #arg do
                install_package(arg[i], mirror, db_version, root, nil)
            end
        elseif cmd == "remove" then
            if #arg < 4 then
                print(":: usage: docker pkg " .. target .. " remove <package> [package...]")
                os.exit(2)
            end
            for i = 4, #arg do
                local pkg_name = arg[i]
                local pkg = mirror[pkg_name]
                if pkg then
                    print(":: removing " .. pkg_name)
                    local ok, err = pcall(os.remove, root .. string.sub(pkg.here, 2))
                    if not ok then
                        print(":: error removing " .. pkg_name .. ": " .. tostring(err))
                    else
                        print(":: removed " .. pkg_name)
                    end
                else
                    print(":: package " .. pkg_name .. " not found")
                end
            end
        elseif cmd == "download" then
            if not arg[4] then
                print(":: usage: docker pkg " .. target .. " download <package> [destination]")
                os.exit(2)
            end
            local pkg_name = arg[4]
            local pkg = mirror[pkg_name]
            if not pkg then
                print(":: package " .. pkg_name .. " not found")
                os.exit(1)
            end
            local dest = arg[5]
            if not dest then dest = pkg_name end
            if string.startswith(dest, "/") then
                dest = root .. string.sub(dest, 2)
            else
                dest = root .. "home/" .. dest
            end
            local dir = parent(dest)
            if dir then mkdirp(dir) end
            print(":: downloading " .. pkg_name)
            local url = server .. "/apps/" .. db_version .. "/" .. pkg.remote
            local ok, stream = pcall(socket.http.rget, url)
            if not ok then
                print(":: error downloading " .. pkg_name .. ": " .. tostring(stream))
                os.exit(1)
            end
            local copied, err = pcall(io.copy, stream, dest)
            if type(stream) == "userdata" then pcall(io.close, stream) end
            if not copied then
                print(":: error downloading " .. pkg_name .. ": " .. tostring(err))
                os.exit(1)
            end
            print(":: downloaded " .. pkg_name .. " to " .. dest)
        elseif cmd == "update" then
            if is_legacy_root(name, root) then
                print(":: package database uses embedded sources for OpenTTY " .. tostring(db_version) .. " (legacy filesystem)")
            else
            local url = server .. "/apps/" .. db_version .. "/sources.lua"
            local ok, body = pcall(socket.http.get, url)
            if not ok or bad_image_body(body) then
                print(":: error updating package database: " .. tostring(body))
                os.exit(1)
            end
            local written, err = pcall(io.write, body, root .. "etc/sources")
            if not written then
                print(":: error updating package database: " .. tostring(err))
                os.exit(1)
            end
            print(":: package database updated")
            end
        elseif cmd == "switch" then
            if not arg[4] then
                print(":: usage: docker pkg " .. target .. " switch <version>")
                os.exit(2)
            end
            if is_legacy_root(name, root) then
                print(":: package database uses embedded sources for OpenTTY " .. tostring(db_version) .. " (legacy filesystem)")
            else
            local url = server .. "/apps/" .. arg[4] .. "/sources.lua"
            local ok, body = pcall(socket.http.get, url)
            if not ok or bad_image_body(body) then
                print(":: error switching package database: " .. tostring(body))
                os.exit(1)
            end
            local written, err = pcall(io.write, body, root .. "etc/sources")
            if not written then
                print(":: error switching package database: " .. tostring(err))
                os.exit(1)
            end
            print(":: package database switched to version " .. arg[4])
            end
        elseif cmd == "list" then
            local listed = mirror
            if arg[4] == "riscv" or arg[4] == "canvas" then
                local flag = arg[4]
                local filtered = {}
                for pkg_name, pkg in pairs(mirror) do
                    if pkg[flag] then filtered[pkg_name] = pkg end
                end
                listed = filtered
            end
            print(":: available packages (" .. #listed .. "):")
            for pkg_name, pkg in pairs(listed) do
                print(pkg_name .. " - " .. tostring(pkg.description))
            end
        elseif cmd == "version" then
            print(":: docker pkg 1.6.0 (fallback)")
            print(":: sources for OpenTTY " .. tostring(db_version))
            print(":: from " .. from)
        else
            print(PKG_USAGE)
            os.exit(2)
        end
    end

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
                local xterm_path = data.xterm_path or "/bin/xterm"
                local function run_container()
                    container_scope(c)
                    local ok, msg = pcall(io.popen, xterm_path, "", true)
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
