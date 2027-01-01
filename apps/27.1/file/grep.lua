#!/bin/lua

-- grep - print lines matching a pattern.
-- Supports -i (ignore case), -n (line numbers), -v (invert), -c (count),
-- -h (no filename prefix), -q (quiet), -e PATTERN and multiple files.

os.setproc("name", "grep")

local function usage()
    print("Usage: grep [-invchq] [-e PATTERN] PATTERN [FILE...]")
    print("  -i  ignore case        -n  prefix line numbers")
    print("  -v  invert match       -c  print match count only")
    print("  -h  no file names      -q  quiet (exit status only)")
end

local ignore_case, show_number, invert, count_only, no_name, quiet = false, false, false, false, false, false
local pattern = nil
local files = {}
local i = 1
while i <= #arg do
    local a = tostring(arg[i])
    if a == "--" then
        i = i + 1
        while i <= #arg do
            if pattern == nil then pattern = tostring(arg[i]) else files[#files + 1] = tostring(arg[i]) end
            i = i + 1
        end
        break
    elseif a == "-h" or a == "--help" then
        usage()
        os.exit(0)
    elseif a == "-e" and arg[i + 1] then
        pattern = tostring(arg[i + 1])
        i = i + 1
    elseif string.startswith(a, "-") and string.len(a) > 1 then
        for j = 2, string.len(a) do
            local flag = string.sub(a, j, j)
            if flag == "i" then ignore_case = true
            elseif flag == "n" then show_number = true
            elseif flag == "v" then invert = true
            elseif flag == "c" then count_only = true
            elseif flag == "h" then no_name = true
            elseif flag == "q" then quiet = true
            else
                print("grep: invalid option -- " .. flag)
                os.exit(2)
            end
        end
    elseif pattern == nil then
        pattern = a
    else
        files[#files + 1] = a
    end
    i = i + 1
end

if pattern == nil then
    usage()
    os.exit(2)
end

local function split_lines(text)
    local result = {}
    local lines = string.split(text or "", "\n")
    for _, line in ipairs(lines) do
        if line ~= "" then result[#result + 1] = line end
    end
    return result
end

local function scan(label, text)
    local matches = 0
    local lines = split_lines(text)
    local needle = ignore_case and string.lower(pattern) or pattern
    for idx, line in ipairs(lines) do
        local hay = ignore_case and string.lower(line) or line
        local hit = string.find(hay, needle, 1, true) ~= nil
        if invert then hit = not hit end
        if hit then
            matches = matches + 1
            if not quiet and not count_only then
                local prefix = ""
                if label and not no_name then prefix = label .. ":" end
                if show_number then prefix = prefix .. idx .. ":" end
                print(prefix .. line)
            end
        end
    end
    if count_only and not quiet then
        if label and not no_name then print(label .. ":" .. matches)
        else print(matches) end
    end
    return matches
end

local total = 0
if #files == 0 then
    total = scan(nil, io.read())
else
    for _, name in ipairs(files) do
        local path = os.join(name)
        local content = io.read(path)
        if content == nil then
            print("grep: " .. name .. ": No such file or directory")
            total = -1
        else
            local label = (#files > 1) and name or nil
            total = total + scan(label, content)
        end
    end
end

if quiet then
    if total > 0 then os.exit(0) else os.exit(1) end
end
if total < 0 and total == 0 then os.exit(2) end
os.exit(total > 0 and 0 or 1)
