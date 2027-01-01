#!/bin/lua

-- Legacy INI package support for OpenTTY 1.9-1.16 resources.
-- Installed by `pkg install legacy` to /lib/legacy.lua.
--
-- The old MIDlet stored packages as RMS record stores and interpreted
-- `key=value` INI files with [ Config ] / [ DISPLAY ] / [ Index ] sections.
-- This module maps that world onto the 27.1 VFS:
--   /java/...             -> /lib/legacy/java/... (installed from apps/1.9)
--   RMS name <name>        -> /home/<name>
--   nano buffer            -> /home/nano
--   $QUERY storage         -> /home/<name>, "show", "nano", or stdout
--   persistent $VAR env    -> /home/.legacy-env
--   import / config / mod / command / file / query / case / process.*

local legacy = {}

legacy.root = "/lib/legacy/java"
legacy.nano = "/home/nano"
legacy.envfile = "/home/.legacy-env"

local function is_ident_char(ch)
    return ch == "_" or (ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z")
end

local function replace(text, from, to)
    local out = ""
    local start = 1
    local len = string.len(from)
    while true do
        local at = string.find(text, from, start, true)
        if not at then return out .. string.sub(text, start) end
        out = out .. string.sub(text, start, at - 1) .. to
        start = at + len
    end
end

-- Expand $VAR and ${VAR} using both the current process environment and the
-- small persistent legacy environment file. Unset variables stay literal so
-- `query` can still recognise an unresolved "$QUERY" setting.
function legacy.expand(text)
    local s = tostring(text or "")
    local env = legacy.env()
    local out = ""
    local pos = 1
    local n = string.len(s)
    while pos <= n do
        local at = string.find(s, "$", pos, true)
        if not at then
            out = out .. string.sub(s, pos)
            break
        end
        out = out .. string.sub(s, pos, at - 1)
        local key, next_pos
        if at < n and string.sub(s, at + 1, at + 1) == "{" then
            local close = string.find(s, "}", at + 2, true)
            if close then
                key = string.sub(s, at + 2, close - 1)
                next_pos = close + 1
            end
        else
            local end_pos = at + 1
            while end_pos <= n and is_ident_char(string.sub(s, end_pos, end_pos)) do end_pos = end_pos + 1 end
            if end_pos > at + 1 then
                key = string.sub(s, at + 1, end_pos - 1)
                next_pos = end_pos
            end
        end
        if key then
            local value = env[key]
            if value ~= nil then out = out .. tostring(value) else out = out .. "$" .. key end
            pos = next_pos
        elseif at < n and string.sub(s, at + 1, at + 1) == "." then
            out = out .. "$"
            pos = at + 2
        else
            out = out .. "$"
            pos = at + 1
        end
    end
    -- The old OpenTTY.env() decoded backslash escapes as well as variables.
    out = replace(out, "\\n", "\n")
    out = replace(out, "\\r", "\r")
    out = replace(out, "\\t", "\t")
    out = replace(out, "\\b", "\b")
    out = replace(out, "\\\\", "\\")
    out = replace(out, "\\.", "\\")
    return out
end

function legacy.env()
    local out = {}
    local data = io.read(legacy.envfile) or ""
    local lines = string.split(data, "\n")
    for i = 1, #lines do
        local line = string.trim(lines[i])
        local eq = string.find(line, "=", 1, true)
        if eq and eq > 1 then
            out[string.trim(string.sub(line, 1, eq - 1))] = string.sub(line, eq + 1)
        end
    end
    local live = os.getenv()
    if type(live) == "table" then
        for k, v in pairs(live) do
            local value = tostring(v)
            if value ~= "nil" then out[k] = value end
        end
    end
    return out
end

local function save_env(env)
    local lines = {}
    for k, v in pairs(env) do
        local name = tostring(k)
        local value = tostring(v)
        if value ~= "nil" and string.find(name, "=", 1, true) == nil and string.find(value, "\n", 1, true) == nil then
            lines[#lines + 1] = name .. "=" .. value
        end
    end
    table.sort(lines)
    io.write(table.concat(lines, "\n") .. "\n", legacy.envfile)
end

function legacy.setenv(key, value)
    if not key or key == "" then return end
    if value == nil then return legacy.unset(key) end
    pcall(os.setenv, key, value)
    local env = legacy.env()
    env[key] = tostring(value)
    save_env(env)
end

function legacy.unset(key)
    if not key or key == "" then return end
    pcall(os.setenv, key, nil)
    local env = legacy.env()
    pcall(java.delete, env, key)
    save_env(env)
end

-- An RMS store is a direct child of /home; absolute paths are kept verbatim.
function legacy.store(name)
    local p = tostring(name or "")
    if p == "" then return "" end
    if string.startswith(p, "/") then return p end
    return "/home/" .. p
end

function legacy.file_exists(path)
    if not path or path == "" then return false end
    local stream = io.open(path)
    if stream then
        pcall(io.close, stream)
        return true
    end
    local entries = io.dirs(path .. "/")
    if entries then
        for _, _ in pairs(entries) do return true end
    end
    if string.startswith(path, "/home/") and string.find(path, "/", 7) == nil then
        local base = string.sub(path, 7) .. "/"
        local home = io.dirs("/home/")
        if home then
            for _, name in pairs(home) do
                if tostring(name) == base then return true end
            end
        end
    end
    return false
end

-- Resolve old /java/... paths, bare RMS package names, and "nano" to
-- locations that exist on the 27.1 VFS.
function legacy.path(name)
    local raw = legacy.expand(name)
    if raw == "" or raw == "nano" then return legacy.nano end
    if string.startswith(raw, "/java/") then
        local rest = string.sub(raw, 7)
        local mapped = legacy.root .. "/" .. rest
        if legacy.file_exists(mapped) then return mapped end
        local home = "/home/" .. rest
        if legacy.file_exists(home) then return home end
        return mapped
    end
    if string.startswith(raw, "/scripts/") then
        local mapped = "/lib/legacy/scripts/" .. string.sub(raw, 10)
        if legacy.file_exists(mapped) then return mapped end
        return mapped
    end
    if string.startswith(raw, "/") then
        if legacy.file_exists(raw) then return raw end
        local home = "/home/" .. string.sub(raw, 2)
        if legacy.file_exists(home) then return home end
        return raw
    end
    local candidates = {
        legacy.root .. "/lib/" .. raw,
        legacy.root .. "/bin/" .. raw,
        "/lib/" .. raw,
        "/home/" .. raw,
        os.join(raw)
    }
    for i = 1, #candidates do
        if legacy.file_exists(candidates[i]) then return candidates[i] end
    end
    return candidates[1]
end

function legacy.decode(text)
    if not text or text == "" then return nil end
    local ok, conf = pcall(table.decode, text)
    if not ok or type(conf) ~= "table" then return nil end
    local out = {}
    for k, v in pairs(conf) do
        if type(k) == "string" and v ~= nil and tostring(v) ~= "nil" then
            out[k] = legacy.expand(tostring(v))
        end
    end
    return out
end

function legacy.source(target, inline)
    if target == "-e" then
        if inline then return legacy.decode(inline) end
        return nil
    end
    if target == nil then return nil end
    local file = legacy.path(target)
    local data = io.read(file)
    if not data or data == "" then
        print("legacy: " .. tostring(target) .. ": not found")
        return nil
    end
    return legacy.decode(data)
end

-- Numeric dotted version comparison (e.g. "27.1" >= "1.12").
function legacy.compare_version(left, right)
    local a = string.split(tostring(left or ""), ".")
    local b = string.split(tostring(right or ""), ".")
    local n = #a
    if #b > n then n = #b end
    for i = 1, n do
        local x = tonumber(a[i]) or 0
        local y = tonumber(b[i]) or 0
        if x < y then return -1 end
        if x > y then return 1 end
    end
    return 0
end

function legacy.check_api(pkg)
    if not pkg["api.version"] then return true end
    local version = legacy.expand(os.getenv("VERSION") or getAppProperty("MIDlet-Version") or "27.1")
    local wanted = pkg["api.version"]
    local mode = pkg["api.match"] or "minimum"
    local ok = false
    if mode == "exact-prefix" then
        ok = string.startswith(version, wanted) or legacy.compare_version(version, wanted) >= 0
    elseif mode == "exact-full" then
        ok = version == wanted
    elseif mode == "maximum" then
        ok = legacy.compare_version(version, wanted) <= 0
    else
        ok = legacy.compare_version(version, wanted) >= 0
    end
    if not ok then
        if pkg["api.error"] then legacy.run(pkg["api.error"]) end
    end
    return ok
end

function legacy.check_require(pkg)
    if not pkg["api.require"] then return true end
    local nodes = string.split(pkg["api.require"], ",")
    for i = 1, #nodes do
        local node = string.trim(nodes[i])
        if node == "lua" and not java.class("Lua") then return false end
        if node == "canvas" and not java.class("LuaCanvas") then return false end
        if node == "devicefs" and not java.class("javax.microedition.io.FileConnection") then return false end
        if node == "prg" and not java.class("javax.microedition.io.PushRegistry") then return false end
    end
    return true
end

-- Legacy `query <host> <data>` with $QUERY-controlled storage.
function legacy.query_args(line)
    local text = legacy.expand(line)
    local head = string.trim(string.split(text, " ")[1])
    if head == "query" or head == "execute" then
        text = string.trim(string.sub(text, string.len(head) + 1))
    end
    local parts = string.split(text, " ")
    local host = string.trim(parts[1] or "")
    local payload = {}
    for i = 2, #parts do payload[#payload + 1] = parts[i] end
    local data = string.trim(table.concat(payload, " "))
    if host == "" then print("query: missing [addr]"); return 1 end
    if data == "" then print("query: missing [data]"); return 1 end
    if not string.startswith(host, "socket://") then host = "socket://" .. host end

    local ok, conn, input, output = pcall(socket.connect, host)
    if not ok or not output or not input then
        print("query: " .. tostring(conn))
        return 1
    end
    pcall(io.write, data .. "\n", output)
    local got, response = pcall(io.read, input, 4096)
    pcall(io.close, output)
    pcall(io.close, input)
    pcall(io.close, conn)
    response = got and tostring(response or "") or ""

    local storage = legacy.env()["QUERY"]
    if storage == nil or storage == "" or storage == "$QUERY" then
        print(response)
        print("query: warning: Query storage setting not found")
        return 0
    end
    if string.lower(storage) == "show" then
        print(response)
        return 0
    end
    if string.lower(storage) == "nano" then
        io.write(response, legacy.nano)
        print("query: data retrived")
        return 0
    end
    local target = legacy.store(storage)
    local status = io.write(response, target)
    if status ~= 0 then
        print("query: cannot write " .. target .. " (status " .. tostring(status) .. ")")
        return 1
    end
    return 0
end

-- Legacy `case [!]METHOD (EXPR) COMMAND` conditional execution.
function legacy.condition(method, expr)
    if method == "file" then
        return legacy.file_exists(legacy.store(expr)) or
               (string.startswith(expr, "/") and legacy.file_exists(legacy.path(expr)))
    elseif method == "root" then
        local roots = io.dirs("/mnt/")
        if roots then
            for _, name in pairs(roots) do
                if tostring(name) == expr then return true end
            end
        end
        return false
    elseif method == "key" then
        return legacy.env()[expr] ~= nil
    elseif method == "alias" then
        local scope = os.scope()
        local aliases = scope and scope["ALIAS"]
        return type(aliases) == "table" and aliases[expr] ~= nil
    elseif method == "trace" then
        return os.getpid(expr) ~= nil
    elseif method == "screen" then
        return graphics.db ~= nil and graphics.db[expr] ~= nil
    elseif method == "thread" then
        return java.thread() == expr or (expr == "MIDletEventQueue" and java.thread() == "MIDlet")
    elseif method == "user" then
        return legacy.env()["USER"] == expr or (expr == "root" and os.getuid() == 0)
    elseif method == "passwd" then
        local env = legacy.env()
        return expr == env["PASSWD"] or (env["PASSWD_HASH"] ~= nil and tostring(string.hash(expr)) == tostring(env["PASSWD_HASH"]))
    end
    return false
end

function legacy.case_args(line)
    local text = legacy.expand(line)
    local head = string.trim(string.split(text, " ")[1])
    if head == "case" or head == "execute" then
        text = string.trim(string.sub(text, string.len(head) + 1))
    end
    local first = string.find(text, "(", 1, true)
    local last = first and string.find(text, ")", first, true) or nil
    if not first or not last then return 2 end
    local method = string.trim(string.sub(text, 1, first - 1))
    local expr = string.trim(string.sub(text, first + 1, last - 1))
    local command = string.trim(string.sub(text, last + 1))
    local negated = string.startswith(method, "!")
    if negated then method = string.sub(method, 2) end
    local matched = legacy.condition(method, expr)
    if matched ~= negated and command ~= "" then
        return legacy.run(command)
    end
    return 0
end

-- Legacy `for $KEY (SOURCE) COMMAND`: iterate the lines of a file, RMS store,
-- inline text, or the nano buffer, setting $KEY for each iteration.
function legacy.for_args(line)
    local text = legacy.expand(line)
    local head = string.trim(string.split(text, " ")[1])
    if head == "for" or head == "execute" then
        text = string.trim(string.sub(text, string.len(head) + 1))
    end
    local first = string.find(text, "(", 1, true)
    local last = first and string.find(text, ")", first, true) or nil
    if not first or not last then return 2 end
    local key = string.trim(string.sub(text, 1, first - 1))
    if string.startswith(key, "$") then key = string.sub(key, 2) end
    if key == "" then return 2 end
    local source = string.trim(string.sub(text, first + 1, last - 1))
    local command = string.trim(string.sub(text, last + 1))
    local data
    if source == "nano" then
        data = io.read(legacy.nano) or ""
    else
        local path = legacy.path(source)
        if legacy.file_exists(path) then data = io.read(path) or "" else data = source end
    end
    local lines = string.split(data, "\n")
    for i = 1, #lines do
        local value = lines[i]
        if value ~= nil and tostring(value) ~= "nil" then
            legacy.setenv(key, value)
            local status = legacy.run(command)
            legacy.unset(key)
            if status ~= 0 then return status end
        end
    end
    return 0
end

local function install_aliases(pkg)
    if not pkg["command"] then return end
    local scope = os.scope()
    if not scope or type(scope["ALIAS"]) ~= "table" then return end
    local keys = string.split(pkg["command"], ",")
    for i = 1, #keys do
        local key = string.trim(keys[i])
        if key ~= "" then
            if pkg[key] then
                scope["ALIAS"][key] = pkg[key]
            else
                print("legacy: no content for alias '" .. key .. "'")
            end
        end
    end
end

local function install_files(pkg)
    if not pkg["file"] then return end
    local keys = string.split(pkg["file"], ",")
    for i = 1, #keys do
        local key = string.trim(keys[i])
        if key ~= "" then
            if pkg[key] then
                io.write(pkg[key], legacy.store(key))
            else
                print("legacy: no content for file '" .. key .. "'")
            end
        end
    end
end

local function install_shell(pkg)
    if not (pkg["shell.name"] and pkg["shell.args"]) then return end
    local scope = os.scope()
    if not scope then return end
    if type(scope["SHELL"]) ~= "table" then scope["SHELL"] = {} end
    local entry = {}
    local keys = string.split(pkg["shell.args"], ",")
    for i = 1, #keys do
        local key = string.trim(keys[i])
        if key ~= "" then entry[key] = pkg[key] or "" end
    end
    scope["SHELL"][pkg["shell.name"]] = entry
end

-- Legacy process.type=server / bind service in a background thread.
local function start_service(pkg)
    local kind = pkg["process.type"]
    if kind ~= "server" and kind ~= "bind" then return end
    local port = tonumber(pkg["process.port"] or "0")
    if not port or port <= 0 then return end
    local ok, server = pcall(socket.server, port)
    if not ok or not server then
        print("legacy: cannot listen on port " .. tostring(port) .. ": " .. tostring(server))
        return
    end
    local response = pkg["process.db"] and io.read(legacy.path(pkg["process.db"])) or ""
    java.run(function()
        while true do
            local accepted, conn, input, output = pcall(socket.accept, server)
            if not accepted or not conn then java.sleep(200)
            else
                local request = pcall(io.read, input, 1024)
                local content = response
                if content == "" then content = legacy.env()["RESPONSE"] or "" end
                pcall(io.write, legacy.expand(content), output)
                pcall(io.close, output)
                pcall(io.close, input)
                pcall(io.close, conn)
            end
        end
    end, "MIDlet-" .. tostring(kind))
end

function legacy.step(step, depth)
    local cmd = string.trim(step)
    if cmd == "" or string.startswith(cmd, "#") then return 0 end
    if string.startswith(cmd, "execute ") then
        cmd = string.trim(string.sub(cmd, 9))
        if cmd == "" then return 0 end
    end

    local head = string.trim(string.split(cmd, " ")[1])
    local rest = string.trim(string.sub(cmd, string.len(head) + 1))
    if head == "set" then
        local eq = string.find(rest, "=", 1, true)
        if eq and eq > 1 then
            legacy.setenv(string.trim(string.sub(rest, 1, eq - 1)), string.trim(string.sub(rest, eq + 1)))
            return 0
        end
    elseif head == "unset" then
        legacy.unset(rest)
        return 0
    elseif head == "case" then
        return legacy.case_args(rest)
    elseif head == "for" then
        return legacy.for_args(rest)
    elseif head == "query" then
        return legacy.query_args(rest)
    elseif head == "import" then
        return legacy.launch(rest, nil, (depth or 0) + 1)
    elseif head == "tick" then
        pcall(graphics.SetTicker, graphics.getCurrent(), rest)
        return 0
    elseif head == "buff" then
        pcall(graphics.SetText, io.stdin, rest)
        return 0
    elseif head == "forget" or head == "true" or head == "false" then
        return 0
    elseif head == "about" then
        local conf = legacy.source(rest)
        if conf then
            if conf["name"] then print(conf["name"] .. " " .. (conf["version"] or "")) end
            if conf["description"] then print(conf["description"]) end
        else
            print("about: " .. tostring(rest) .. ": not found")
        end
        return 0
    end

    local ok, status = pcall(os.execute, cmd)
    if not ok then
        print("legacy: " .. tostring(status))
        return 1
    end
    return status or 0
end

-- Run a legacy command chain (`;` steps, `&` steps handled by os.execute).
function legacy.run(command, depth)
    if not command then return 0 end
    local line = legacy.expand(command)
    local steps = string.split(line, ";")
    local status = 0
    for i = 1, #steps do
        local step = string.trim(steps[i])
        if step ~= "" then
            local result = legacy.step(step, depth or 0)
            if result ~= 0 then status = result end
        end
    end
    return status
end

-- Load an INI package from a file or inline text (old `importScript`).
function legacy.launch(source, inline, depth, seen)
    depth = depth or 0
    if depth > 8 then
        print("legacy: include depth exceeded")
        return 8
    end
    seen = seen or {}
    local path = nil
    local content = inline
    if source == "-e" then source = nil end
    if source then
        path = legacy.path(source)
        if seen[path] then return 0 end
        seen[path] = true
        if not legacy.file_exists(path) then
            print("launch: " .. tostring(source) .. ": not found")
            return 127
        end
        content = inline or io.read(path)
    end
    if seen["(inline)"] and not path then return 0 end
    if not path then seen["(inline)"] = true end

    local pkg = legacy.decode(content)
    if not pkg then
        print("launch: " .. tostring(source or "(inline)") .. ": malformed package")
        return 2
    end

    if not legacy.check_api(pkg) then return 3 end
    if not legacy.check_require(pkg) then
        if pkg["api.error"] then legacy.run(pkg["api.error"]) end
        return 3
    end

    if pkg["process.name"] then
        os.setproc("name", pkg["process.name"])
        os.setproc(false)
    end
    if pkg["process.port"] then
        legacy.setenv("PORT", pkg["process.port"])
    end
    start_service(pkg)

    if pkg["include"] then
        local includes = string.split(pkg["include"], ",")
        for i = 1, #includes do
            local item = string.trim(includes[i])
            if item ~= "" then
                local status = legacy.launch(item, nil, depth + 1, seen)
                if status ~= 0 then
                    if pkg["include.error"] then legacy.run(pkg["include.error"]) end
                    return status
                end
            end
        end
    end

    if pkg["config"] then
        local status = legacy.run(pkg["config"], depth)
        if status ~= 0 then return status end
    end
    if pkg["mod"] then
        local mod = pkg["mod"]
        local name = pkg["process.name"] or "MIDlet-MOD"
        java.run(function()
            while true do
                pcall(legacy.run, mod, depth)
                java.sleep(250)
            end
        end, name)
    end

    install_aliases(pkg)
    install_files(pkg)
    install_shell(pkg)

    if pkg["version"] then os.setproc("version", pkg["version"]) end
    return 0
end

function legacy.info(source)
    local conf = legacy.source(source)
    if not conf then return 127 end
    if conf["name"] then print(conf["name"] .. " " .. (conf["version"] or "")) end
    if conf["description"] then print(conf["description"]) end
    return 0
end

return legacy
