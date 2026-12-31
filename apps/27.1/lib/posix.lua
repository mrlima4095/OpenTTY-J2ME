#!/bin/lua

-- Shared path, existence and test-expression helpers for the optional POSIX
-- command set (installed by `pkg install` to /lib/posix.lua).

local posix = {}

local roots = {
    ["/"] = true, ["/bin"] = true, ["/etc"] = true, ["/lib"] = true,
    ["/boot"] = true, ["/home"] = true, ["/tmp"] = true, ["/mnt"] = true,
    ["/dev"] = true, ["/proc"] = true, ["/root"] = true
}

local unary_ops = {
    ["-e"] = true, ["-f"] = true, ["-d"] = true, ["-s"] = true,
    ["-r"] = true, ["-w"] = true, ["-x"] = true, ["-z"] = true, ["-n"] = true,
    ["-b"] = true, ["-c"] = true, ["-L"] = true, ["-h"] = true,
    ["-p"] = true, ["-S"] = true, ["-t"] = true
}

local binary_ops = {
    ["="] = true, ["=="] = true, ["!="] = true, ["<"] = true, [">"] = true,
    ["-eq"] = true, ["-ne"] = true, ["-lt"] = true, ["-le"] = true,
    ["-gt"] = true, ["-ge"] = true, ["-nt"] = true, ["-ot"] = true
}

function posix.norm(path)
    local p = tostring(path or "")
    if p == "" then return "/" end
    p = os.join(p)
    while string.len(p) > 1 and string.endswith(p, "/") do
        p = string.sub(p, 1, string.len(p) - 1)
    end
    return p == "" and "/" or p
end

function posix.dirname(path)
    local p = posix.norm(path)
    if p == "/" then return "/" end
    local slash = string.len(p)
    while slash > 1 and string.sub(p, slash, slash) ~= "/" do slash = slash - 1 end
    if slash <= 1 then return "/" end
    return string.sub(p, 1, slash - 1)
end

function posix.basename(path)
    local p = posix.norm(path)
    if p == "/" then return "/" end
    local slash = string.len(p)
    while slash >= 1 and string.sub(p, slash, slash) ~= "/" do slash = slash - 1 end
    return string.sub(p, slash + 1)
end

local function has_entries(path)
    local entries = io.dirs(path)
    if not entries then return false end
    for _ in pairs(entries) do return true end
    return false
end

-- Return child names of a directory, skipping the "." and ".." markers that
-- OpenTTY's writable-directory table injects.
function posix.entries(path)
    local list = {}
    local entries = io.dirs(posix.norm(path) .. "/")
    if not entries then return list end
    for _, name in pairs(entries) do
        local entry = tostring(name)
        if entry ~= "." and entry ~= ".." then list[#list + 1] = entry end
    end
    return list
end

function posix.isdir(path)
    local p = posix.norm(path)
    if roots[p] then return true end
    if has_entries(p .. "/") then return true end
    -- A trailing slash explicitly marks a directory, and /home/<user> may be
    -- an empty RMS directory marker with no children yet.
    if string.endswith(tostring(path or ""), "/") then
        local parent = posix.dirname(p)
        if roots[parent] or has_entries(parent .. "/") then return true end
    end
    if string.startswith(p, "/home/") and string.find(p, "/", 7) == nil then
        local base = posix.basename(p) .. "/"
        local home = io.dirs("/home/")
        if home then
            for _, name in pairs(home) do
                if tostring(name) == base then return true end
            end
        end
    end
    return false
end

function posix.exists(path)
    local p = posix.norm(path)
    return posix.isdir(p) or io.read(p) ~= ""
end

function posix.file_content(path)
    local p = posix.norm(path)
    if posix.isdir(p) then return nil end
    local content = io.read(p)
    if content == "" and not posix.exists(p) then return nil end
    return content
end

function posix.default_path()
    local p = os.getenv("PATH")
    if not p or p == "" then return "/bin" end
    return p
end

function posix.paths()
    local list = {}
    local path = posix.default_path()
    local start = 1
    while true do
        local sep = string.find(path, ":", start, true)
        if not sep then
            list[#list + 1] = string.sub(path, start)
            break
        end
        list[#list + 1] = string.sub(path, start, sep - 1)
        start = sep + 1
    end
    return list
end

function posix.find_program(name)
    if not name or name == "" then return nil end
    if string.find(name, "/", 1, true) then
        local p = posix.norm(name)
        if posix.exists(p) and not posix.isdir(p) then return p end
        return nil
    end
    local dirs = posix.paths()
    for i = 1, #dirs do
        local dir = dirs[i]
        if dir == "" then dir = "/bin" end
        local candidate = posix.norm(dir .. "/" .. name)
        if posix.exists(candidate) and not posix.isdir(candidate) then return candidate end
    end
    return nil
end

local function unary(op, arg)
    if op == "-n" then return arg ~= "" end
    if op == "-z" then return arg == "" end
    if op == "-e" then return posix.exists(arg) end
    if op == "-f" then return posix.exists(arg) and not posix.isdir(arg) end
    if op == "-d" then return posix.isdir(arg) end
    if op == "-s" then
        local content = posix.file_content(arg)
        return content ~= nil and content ~= ""
    end
    if op == "-r" or op == "-w" then return posix.exists(arg) end
    if op == "-x" then
        local p = posix.find_program(arg)
        return p ~= nil
    end
    return false
end

local function binary(op, left, right)
    if op == "=" or op == "==" then return left == right end
    if op == "!=" then return left ~= right end
    if op == "<" then return left < right end
    if op == ">" then return left > right end
    local a = tonumber(left)
    local b = tonumber(right)
    if a == nil then a = 0 end
    if b == nil then b = 0 end
    if op == "-eq" then return a == b end
    if op == "-ne" then return a ~= b end
    if op == "-lt" then return a < b end
    if op == "-le" then return a <= b end
    if op == "-gt" then return a > b end
    if op == "-ge" then return a >= b end
    return false
end

local function atom(tokens, i)
    local n = #tokens
    if i > n then return false, i end
    local a = tokens[i]
    if a == "!" then
        local value, next_i = atom(tokens, i + 1)
        return not value, next_i
    end
    if unary_ops[a] then return unary(a, tokens[i + 1] or ""), i + 2 end
    if i + 1 <= n and binary_ops[tokens[i + 1]] then
        return binary(tokens[i + 1], a, tokens[i + 2] or ""), i + 3
    end
    return a ~= "", i + 1
end

function posix.eval(args)
    local tokens = {}
    for i = 1, #args do
        local a = tostring(args[i])
        if a ~= "[" and a ~= "]" then tokens[#tokens + 1] = a end
    end
    if #tokens == 0 then return false end

    local value, i = atom(tokens, 1)
    while i <= #tokens do
        if tokens[i] == "-a" then
            local rhs, next_i = atom(tokens, i + 1)
            value = value and rhs
            i = next_i
        elseif tokens[i] == "-o" then
            local rest = {}
            for j = i + 1, #tokens do rest[#rest + 1] = tokens[j] end
            return value or posix.eval(rest)
        else
            break
        end
    end
    return value
end

-- Strip a leading `test` / `[` and a trailing `]` so `if`, `while` and `test`
-- all share the same expression evaluator.
function posix.condition(tokens)
    local expr = {}
    for i = 1, #tokens do
        local a = tostring(tokens[i])
        if a ~= ";" then expr[#expr + 1] = a end
    end
    if expr[1] == "test" then
        local rest = {}
        for j = 2, #expr do rest[#rest + 1] = expr[j] end
        expr = rest
    end
    if expr[1] == "[" then
        local rest = {}
        for j = 2, #expr do
            if expr[j] ~= "]" then rest[#rest + 1] = expr[j] end
        end
        expr = rest
    end
    return expr
end

function posix.command(tokens)
    local parts = {}
    for i = 1, #tokens do
        local a = tostring(tokens[i])
        if a ~= ";" and a ~= "fi" and a ~= "done" then parts[#parts + 1] = a end
    end
    return table.concat(parts, " ")
end

return posix
