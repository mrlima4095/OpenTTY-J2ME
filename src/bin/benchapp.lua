#!/bin/lua
-- benchapp.lua - run both OpenTTY benchmark twins on the device and show the
-- results in a LCDUI Form.
--
-- The Lua twin (/bin/bench.lua) and the RISC-V ELF twin (/bin/bench) do the
-- same eight tests with the same sizes; matching checksums make the timing
-- comparison meaningful. This app is launched by /bin/init at boot.
--
-- Usage:
--   benchapp [scale]     scale multiplies the loop counts (default 1)

local scale = 1
if arg and arg[1] then scale = tonumber(arg[1]) or 1 end
if scale < 1 then scale = 1 end

local NAMES = { "sum_loop", "calls", "fib", "sieve", "sort", "string", "array", "alloc" }
local RUN_ARGS = scale .. " 1 /tmp/"

local screen = graphics.new("screen", "OpenTTY Benchmark")
local results = graphics.new("buffer", { label = "", value = "Starting...", style = "monospace" })
local stdin = graphics.new("field", { label = "[bench]$", value = "", length = 256, mode = "" })
local runCmd = graphics.new("command", { label = "Run", type = "ok", priority = 1 })
local switchCmd = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })

os.setproc("name", "bench")
graphics.append(screen, results)
graphics.append(screen, stdin)
graphics.addCommand(screen, runCmd)
graphics.addCommand(screen, switchCmd)
graphics.db["bench"] = screen

local function pad(s, width)
    s = tostring(s)
    while string.len(s) < width do s = s .. " " end
    return s
end

local function speedup(luaMs, cMs)
    if cMs <= 0 then return "-" end
    local t = luaMs * 10 / cMs
    local digit = t - t % 1
    local whole = (digit - digit % 10) / 10
    return whole .. "." .. (digit % 10) .. "x"
end

local function parseReport(text)
    local rows = {}
    local lines = string.split(text or "", "\n")
    for i = 1, #lines do
        local parts = string.split(string.trim(lines[i]), " ")
        if #parts == 4 and string.find(parts[2], "=") and string.find(parts[3], "=") and string.find(parts[4], "=") then
            local row = { name = parts[1] }
            for j = 2, 4 do
                local pair = string.split(parts[j], "=")
                if #pair == 2 then row[pair[1]] = pair[2] end
            end
            rows[row.name] = row
        end
    end
    return rows
end

local function runSuite()
    graphics.SetText(results, "Running Lua + RISC-V benchmarks (scale=" .. scale .. ")...")
    graphics.display(screen)

    local luaStatus = io.popen("/bin/bench.lua", RUN_ARGS .. "bench-lua.txt", true)
    local cStatus = io.popen("/bin/bench", RUN_ARGS .. "bench-c.txt", true)
    local luaText = io.read("/tmp/bench-lua.txt") or ""
    local cText = io.read("/tmp/bench-c.txt") or ""

    pcall(io.write, luaText, "/mnt/opentty/benchapp-lua.txt")
    pcall(io.write, cText, "/mnt/opentty/benchapp-c.txt")

    local luaRows = parseReport(luaText)
    local cRows = parseReport(cText)
    local out = {
        "OpenTTY " .. getAppProperty("MIDlet-Version") .. " Benchmark",
        "scale=" .. scale .. " passes=1 (Lua vs C/RV32)",
        "",
        pad("test", 10) .. pad("n", 7) .. pad("c ms", 7) .. pad("lua ms", 8) .. pad("speed", 8) .. "checksum"
    }

    local cTotal, luaTotal, matched, count = 0, 0, 0, 0
    for i = 1, #NAMES do
        local name = NAMES[i]
        local cRow, luaRow = cRows[name], luaRows[name]
        if cRow and luaRow then
            local cm = tonumber(cRow.ms) or 0
            local lm = tonumber(luaRow.ms) or 0
            local ck = cRow.checksum or "?"
            cTotal = cTotal + cm
            luaTotal = luaTotal + lm
            count = count + 1
            if ck == luaRow.checksum then matched = matched + 1 else ck = ck .. "!" end
            out[#out + 1] = pad(name, 10) .. pad(cRow.n or "?", 7) .. pad(cm, 7) ..
                pad(lm, 8) .. pad(speedup(lm, cm), 8) .. ck
        else
            out[#out + 1] = pad(name, 10) .. "  missing (" .. tostring(luaStatus) .. "/" .. tostring(cStatus) .. ")"
        end
    end

    out[#out + 1] = pad("total", 10) .. " " .. pad("ms", 6) .. pad(cTotal, 7) .. pad(luaTotal, 8) ..
        pad(speedup(luaTotal, cTotal), 8)
    out[#out + 1] = ""
    out[#out + 1] = "checksums: " .. matched .. "/" .. count ..
        (matched == 8 and " OK" or " MISMATCH")
    out[#out + 1] = "Run: repeat   Switch to...: xterm"

    graphics.SetText(results, table.concat(out, "\n"))
    graphics.display(screen)
end

graphics.handler(screen, {
    [runCmd] = function(command)
        if command and string.trim(command) ~= "" then
            graphics.SetText(stdin, "")
            local ok, msg = pcall(os.execute, command)
            if not ok then graphics.SetText(results, tostring(msg)) end
        else
            runSuite()
        end
    end,
    [switchCmd] = function() graphics.taskmngr() end
})

runSuite()
