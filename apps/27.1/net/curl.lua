#!/bin/lua

-- curl - HTTP/TCP client for OpenTTY.
-- Usage:
--   curl URL                  GET and print the response body
--   curl -o FILE URL          GET and save the body to FILE
--   curl -t HOST PORT [DATA]  open a raw TCP socket and exchange data
--   curl -s PID REQUEST [ARG] call an os.request kernel handler

local libcore = require("libcore")

os.setproc("name", "curl")

local function usage()
    print("Usage: curl [URL]")
    print("       curl -o FILE URL")
    print("       curl -t HOST PORT [DATA]")
    print("       curl -s PID REQUEST [ARG]")
end

local function parse_url(url)
    if string.startswith(url, "http://") or string.startswith(url, "https://") then return url end
    return "http://" .. url
end

local function report_failure(url, err)
    print("curl: " .. tostring(err))
    if string.startswith(url, "https://") then
        print("curl: HTTPS/TLS is not supported by this J2ME runtime; use an http:// URL instead")
    end
end

local function http_get(url)
    local ok, body, status = pcall(socket.http.get, url)
    if not ok then return nil, tostring(body) end
    return body, tonumber(status)
end

local arg1 = arg[1]

if arg1 == "-o" then
    if not arg[2] or not arg[3] then
        print("curl: -o requires FILE and URL")
        usage()
        os.exit(2)
    end
    local url = parse_url(arg[3])
    local body, status = http_get(url)
    if body == nil then
        report_failure(url, status)
        os.exit(6)
    end
    local code = io.write(body, os.join(arg[2]))
    if code ~= 0 then
        print("curl: " .. arg[2] .. ": " .. libcore.errormsg(code))
        os.exit(23)
    end
    if status and status ~= 200 then
        print("curl: HTTP " .. status)
    end
    os.exit(status == 200 and 0 or 22)
elseif arg1 == "-t" then
    if not arg[2] or not arg[3] then
        print("curl: -t requires HOST and PORT")
        usage()
        os.exit(2)
    end
    local ok, conn, i, o = pcall(socket.connect, "socket://" .. arg[2] .. ":" .. arg[3])
    if not ok then
        print("curl: " .. arg[2] .. ":" .. arg[3] .. ": " .. tostring(conn))
        os.exit(7)
    end
    if arg[4] then
        local wok, werr = pcall(io.write, arg[4], o)
        if not wok then
            print("curl: write failed: " .. tostring(werr))
            pcall(io.close, conn, i, o)
            os.exit(56)
        end
    end
    local rok, msg = pcall(io.read, i, 2048)
    if rok and msg and msg ~= "" then
        print(msg)
    elseif not rok then
        print("curl: read failed: " .. tostring(msg))
    end
    pcall(io.close, conn, i, o)
    os.exit(0)
elseif arg1 == "-s" then
    if not arg[2] or not arg[3] then
        print("curl: -s requires PID and REQUEST")
        usage()
        os.exit(2)
    end
    local ok, res = pcall(os.request, tonumber(arg[2]) or arg[2], arg[3], arg[4])
    if not ok then
        print("curl: " .. tostring(res))
        os.exit(1)
    end
    if res ~= nil then print(res) end
    os.exit(0)
elseif arg1 == nil or arg1 == "-h" or arg1 == "--help" then
    usage()
    os.exit(arg1 == nil and 2 or 0)
elseif string.startswith(arg1, "-") and string.len(arg1) > 1 then
    print("curl: unknown option -- " .. string.sub(arg1, 2))
    usage()
    os.exit(2)
else
    local url = parse_url(arg1)
    local body, status = http_get(url)
    if body == nil then
        report_failure(url, status)
        os.exit(6)
    end
    print(body)
    os.exit(0)
end
