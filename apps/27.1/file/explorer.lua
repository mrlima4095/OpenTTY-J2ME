#!/bin/lua

-- Explorer: the on-device file manager. It browses the OpenTTY virtual
-- filesystem and the mounted storage, opens text files in nano and provides
-- create, rename, copy, move and delete for one entry or a multi-selection.
--
-- Loading this file with EXPLORER_AS_MODULE set returns the path helpers
-- without starting the UI (used by the host-side tests).

local ROOT_TITLE = "Explorer"

local cwd = "/"
local screen = nil

-- | Path helpers -------------------------------------------------------------

local function countEntries(t)
    if type(t) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function trimSlash(path)
    if path == nil then return nil end
    while #path > 1 and string.sub(path, -1) == "/" do
        path = string.sub(path, 1, -2)
    end
    return path
end

local function join(base, name)
    name = name or ""
    if base == nil or base == "" or base == "/" then return "/" .. name end
    if string.sub(base, -1) == "/" then return base .. name end
    return base .. "/" .. name
end

local function baseName(path)
    path = trimSlash(path)
    if path == nil or path == "" then return "" end
    local i = #path
    while i > 0 do
        if string.sub(path, i, i) == "/" then return string.sub(path, i + 1) end
        i = i - 1
    end
    return path
end

local function parentOf(path)
    path = trimSlash(path)
    if path == nil or path == "" or path == "/" then return nil end
    local i = #path
    while i > 0 do
        if string.sub(path, i, i) == "/" then
            local dir = string.sub(path, 1, i - 1)
            if dir == "" then return "/" end
            return dir
        end
        i = i - 1
    end
    return "/"
end

-- A trailing slash is the directory marker used by the listings; anything
-- else is a folder only when it has entries (an empty folder cannot be told
-- apart from a file through io.dirs alone).
local function isDirectory(path)
    if path == nil or path == "" or path == "/" then return true end
    if string.sub(path, -1) == "/" then return true end
    return countEntries(io.dirs(path)) > 0
end

local function pathExists(path)
    path = trimSlash(path)
    if path == nil or path == "" then return false end
    if isDirectory(path) then return true end
    local stream = io.open(path)
    if stream == nil then return false end
    io.close(stream)
    return true
end

local function targetExists(path)
    return isDirectory(path) or pathExists(path)
end

local function resolvePath(base, path)
    if path == nil then return nil end
    path = string.trim(path)
    if path == "" then return nil end
    if string.sub(path, 1, 1) == "/" then return trimSlash(path) end
    return trimSlash(join(base, path))
end

-- True when `path` is `folder` itself or lives below it (used to refuse
-- copying/moving a folder into its own subtree).
local function isInside(path, folder)
    local item = trimSlash(path)
    local dir = trimSlash(folder)
    if item == nil or dir == nil then return false end
    if dir == "/" then return true end
    return item == dir or string.startswith(item, dir .. "/")
end

local function collectNames(path)
    local entries = io.dirs(path)
    local names = {}
    if type(entries) == "table" then
        for _, name in pairs(entries) do
            name = tostring(name)
            if name ~= ".." and name ~= "." and name ~= "" then
                names[#names + 1] = name
            end
        end
    end
    table.sort(names)
    return names
end

-- Looks the name up in the parent listing so an empty folder (which io.open
-- cannot open and io.dirs cannot list) still counts as existing.
local function childExists(dir, name)
    local names = collectNames(dir)
    for i = 1, #names do
        if trimSlash(names[i]) == name then return true end
    end
    return false
end

-- Recursive delete. os.remove alone only empties real folders when they are
-- empty and the RMS/vfs backends reject non-empty ones.
local function removeTree(path)
    path = trimSlash(path)
    if path == nil or path == "" or path == "/" then return 2 end
    if isDirectory(path) then
        local names = collectNames(path)
        for i = 1, #names do
            local status = removeTree(join(path, names[i]))
            if status ~= 0 then return status end
        end
    end
    return tonumber(os.remove(path)) or 0
end

-- Recursive copy built on io.copy (there is no os.rename/io.move native).
local function copyTree(src, dst)
    src = trimSlash(src)
    dst = trimSlash(dst)
    if src == nil or dst == nil or src == "" or dst == "" then return 2 end
    if isDirectory(src) then
        local status = tonumber(os.mkdir(dst)) or 0
        if status ~= 0 and status ~= 128 then return status end
        local names = collectNames(src)
        for i = 1, #names do
            local child = copyTree(join(src, names[i]), join(dst, names[i]))
            if child ~= 0 then return child end
        end
        return 0
    end
    return tonumber(io.copy(src, dst)) or 0
end

local function movePath(src, dst)
    local status = copyTree(src, dst)
    if status ~= 0 then return status end
    return removeTree(src)
end

local function statusMessage(code)
    code = tonumber(code) or 0
    if code == 0 then return nil end
    if code == 2 then return "invalid argument"
    elseif code == 3 then return "unsupported operation"
    elseif code == 5 then return "read-only storage"
    elseif code == 13 then return "permission denied"
    elseif code == 20 then return "not a directory"
    elseif code == 21 then return "not a file"
    elseif code == 127 then return "not found"
    elseif code == 128 then return "already exists"
    else return "I/O error (" .. code .. ")" end
end

-- | Screen helpers -----------------------------------------------------------

local function showMessage(title, text, backTo)
    local box = graphics.new("alert", title or "Explorer", text or "", { type = "info" })
    local ok = graphics.new("command", { label = "OK", type = "ok", priority = 1 })

    graphics.addCommand(box, ok)
    graphics.handler(box, {
        [ok] = function()
            graphics.display(backTo or screen)
        end
    })
    graphics.display(box)
end

local function confirm(title, text, onYes, backTo)
    local box = graphics.new("alert", title or "Explorer", text or "", { type = "confirm" })
    local yes = graphics.new("command", { label = "Yes", type = "ok", priority = 1 })
    local no = graphics.new("command", { label = "No", type = "back", priority = 1 })

    graphics.addCommand(box, yes)
    graphics.addCommand(box, no)
    graphics.handler(box, {
        [yes] = function()
            onYes()
        end,
        [no] = function()
            graphics.display(backTo or screen)
        end
    })
    graphics.display(box)
end

local function askText(title, label, value, onDone, backTo)
    local form = graphics.new("screen", title)
    local ok = graphics.new("command", { label = "OK", type = "ok", priority = 1 })
    local cancel = graphics.new("command", { label = "Cancel", type = "back", priority = 1 })

    graphics.append(form, { type = "field", label = label, value = value or "", length = 512 })
    graphics.addCommand(form, ok)
    graphics.addCommand(form, cancel)
    graphics.handler(form, {
        [ok] = function(text)
            onDone(text)
        end,
        [graphics.fire] = function(text)
            onDone(text)
        end,
        [cancel] = function()
            graphics.display(backTo or screen)
        end
    })
    graphics.display(form)
end

local function report(action, status, backTo)
    local message = statusMessage(status)
    if message == nil then message = "unknown error" end
    showMessage(action .. " failed", message, backTo)
end

local function labelForPath(path)
    local label = baseName(path)
    if label == "" then label = trimSlash(path) end
    if isDirectory(path) then return label .. "/" end
    return label
end

local function describePaths(paths, limit)
    local max = limit or 8
    local out = ""
    for i = 1, #paths do
        if i > max then
            out = out .. "\n ... and " .. (#paths - max) .. " more"
            break
        end
        if i > 1 then out = out .. "\n" end
        out = out .. " " .. labelForPath(paths[i])
    end
    return out
end

local function collect(...)
    -- The runtime stores `...` in one table; stock Lua keeps real varargs.
    local first = ...
    local total = select("#", ...)
    if type(first) == "table" and total == #first then return first end
    local items = {}
    for i = 1, total do items[i] = select(i, ...) end
    return items
end

-- | Browsing -----------------------------------------------------------------

local populate

local function goUp()
    local up = parentOf(cwd)
    if up ~= nil then populate(up) else os.exit(0) end
end

local function refresh()
    populate(cwd)
    os.setproc("screen", screen)
    graphics.display(screen)
end

-- Visual viewer used only when nano cannot be executed.
local function viewFallback(path)
    local content = io.read(path)
    if content == nil or content == "" then
        content = "(empty file)"
    end

    local box = graphics.new("edit", path, content)
    local close = graphics.new("command", { label = "Close", type = "back", priority = 1 })
    graphics.addCommand(box, close)
    graphics.handler(box, {
        [close] = function() graphics.display(screen) end,
        [graphics.fire] = function() graphics.display(screen) end,
    })
    graphics.display(box)
end

-- Text files are opened in nano.
local function showFile(path)
    local ok, res = pcall(io.popen, "/bin/nano", '"' .. path .. '"', false)
    local status = 0
    if not ok then
        status = 1
    elseif type(res) == "table" then
        status = tonumber(res[1]) or 0
    else
        status = tonumber(res) or 0
    end

    if status ~= 0 then
        viewFallback(path)
    else
        -- nano keeps running in its own screen (its process stays registered),
        -- so only refresh the list underneath: displaying the explorer here
        -- would hide the editor the user just opened.
        populate(cwd)
    end
end

populate = function(dir)
    cwd = trimSlash(dir or "/")
    if cwd == "" then cwd = "/" end
    graphics.clear(screen)

    if cwd == "/" then
        graphics.SetTitle(screen, ROOT_TITLE)
        local names = collectNames("/")
        for i = 1, #names do
            local name = names[i]
            local full = join("/", name)
            if string.sub(name, -1) ~= "/" and isDirectory(full) then
                name = name .. "/"
            end
            graphics.append(screen, name)
        end
        return
    end

    graphics.SetTitle(screen, "Explorer: " .. cwd)
    graphics.append(screen, "..")

    local names = collectNames(cwd)
    for i = 1, #names do
        local name = names[i]
        local full = join(cwd, name)
        if string.sub(name, -1) ~= "/" and isDirectory(full) then
            name = name .. "/"
        end
        graphics.append(screen, name)
    end
end

local function navigate(item)
    if item == nil or item == "" then return end

    local isDirItem = string.sub(item, -1) == "/"
    if isDirItem then item = string.sub(item, 1, -2) end
    if item == "" then return end

    if item == ".." then
        goUp()
        return
    end

    local target = join(cwd, item)

    -- Root entries are mounts: always folders.
    if cwd == "/" or isDirItem or isDirectory(target) then
        populate(target)
    else
        showFile(target)
    end
end

-- | File operations ----------------------------------------------------------

local function itemPath(item)
    if item == nil or item == "" or item == ".." then return nil end
    if cwd == "/" or cwd == "" then return nil end
    return join(cwd, item)
end

-- Run the selected file as a program (Lua/ELF/shell script) with io.popen.
-- The child writes straight into a live StringItem buffer on a Form, so its
-- output appears as it is produced while the job runs in a background thread.
local function runProgram(item)
    local path = itemPath(item)
    if path == nil then
        showMessage("Run", "Select a file inside a folder.")
        return
    end
    if isDirectory(path) then
        showMessage("Run", "Select a file, not a folder.")
        return
    end

    local form = graphics.new("screen", path)
    local statusItem = graphics.new("buffer", { label = "Status", value = "Running..." })
    local buffer = graphics.new("buffer", { label = "", value = "" })
    local backCmd = graphics.new("command", { label = "Back", type = "back", priority = 1 })
    local switchCmd = graphics.new("command", { label = "Switch to...", type = "screen", priority = 2 })

    graphics.append(form, statusItem)
    graphics.append(form, buffer)
    graphics.addCommand(form, backCmd)
    graphics.addCommand(form, switchCmd)
    graphics.handler(form, {
        [backCmd] = refresh,
        [switchCmd] = graphics.taskmngr
    })

    os.setproc("screen", form)
    graphics.display(form)

    -- Passing the StringItem as io.popen's output makes midlet.print update it
    -- live; java.run keeps the UI event thread free while the program runs.
    java.run(function()
        local ok, res = pcall(io.popen, path, "", true, buffer)
        local status = 0
        local message = ""
        if not ok then
            status = 1
            message = "Error: " .. tostring(res)
        elseif type(res) == "table" then
            status = tonumber(res[1]) or 0
        else
            status = tonumber(res) or 0
        end

        if status == 0 then
            graphics.SetText(statusItem, "Finished (exit 0)")
            graphics.SetTitle(form, "Done: " .. path)
        else
            if message ~= "" then
                graphics.append(form, { type = "text", label = "Exit: " .. status, value = message })
            end
            graphics.SetText(statusItem, "Failed (exit " .. status .. ")")
            graphics.SetTitle(form, "Run failed: " .. path)
        end
    end, "Run " .. path)
end

local function deleteOne(item)
    local path = itemPath(item)
    if path == nil then
        showMessage("Delete", "Select an entry inside a folder (the root only lists mount points).")
        return
    end

    confirm("Delete", "Delete " .. labelForPath(path) .. "?", function()
        local status = removeTree(path)
        if status ~= 0 then
            report("Delete", status)
        else
            refresh()
        end
    end)
end

local function renameOne(item)
    local path = itemPath(item)
    if path == nil then
        showMessage("Rename", "Select an entry inside a folder.")
        return
    end

    local name = baseName(path)
    askText("Rename", "New name", name, function(text)
        local newName = string.trim(text or "")
        if newName == "" then
            showMessage("Rename", "Type a new name.")
            return
        end
        if newName == name then
            refresh()
            return
        end
        if string.find(newName, "/") then
            showMessage("Rename", "A name cannot contain '/'.")
            return
        end

        local dir = parentOf(path) or "/"
        local target = join(dir, newName)
        if childExists(dir, newName) or targetExists(target) then
            showMessage("Rename", "Already exists: " .. target)
            return
        end

        local status = movePath(path, target)
        if status ~= 0 then
            report("Rename", status)
        else
            refresh()
        end
    end)
end

-- Shared by single-entry and multi-selection move/copy: ask once for the
-- destination folder, then transfer every source into it.
local function transfer(paths, action, backTo)
    if #paths == 0 then
        showMessage(action, "Select at least one entry.", backTo)
        return
    end

    for i = 1, #paths do
        if paths[i] == "/" or parentOf(paths[i]) == nil then
            showMessage(action, "This location cannot be changed.", backTo)
            return
        end
    end

    askText(action, "Destination folder", cwd, function(text)
        local dest = resolvePath(cwd, text)
        if dest == nil then
            showMessage(action, "Type a destination folder.", backTo)
            return
        end
        if not isDirectory(dest) then
            showMessage(action, "Not a folder: " .. dest, backTo)
            return
        end

        for i = 1, #paths do
            local source = trimSlash(paths[i])
            local target = join(dest, baseName(source))

            if isInside(dest, source) then
                showMessage(action, "Cannot put a folder inside itself.", backTo)
                return
            end
            if childExists(dest, baseName(source)) or targetExists(target) then
                showMessage(action, "Already exists: " .. target, backTo)
                return
            end
        end

        local failure = 0
        for i = 1, #paths do
            local source = trimSlash(paths[i])
            local target = join(dest, baseName(source))
            local status = 0

            if action == "Move" then
                status = movePath(source, target)
            else
                status = copyTree(source, target)
            end

            if status ~= 0 and failure == 0 then failure = status end
        end

        if failure ~= 0 then
            report(action, failure)
        else
            refresh()
        end
    end, backTo)
end

local function transferOne(item, action)
    local path = itemPath(item)
    if path == nil then
        showMessage(action, "Select an entry inside a folder.")
        return
    end
    transfer({ path }, action)
end

local function createEntry(wantFolder)
    local action = wantFolder and "New folder" or "New file"
    if cwd == "" then
        showMessage(action, "Open a folder first.")
        return
    end

    askText(action, "Name", "", function(text)
        local name = string.trim(text or "")
        if name == "" then
            showMessage(action, "Type a name.")
            return
        end
        if string.find(name, "/") then
            showMessage(action, "A name cannot contain '/'.")
            return
        end

        local target = join(cwd, name)
        if childExists(cwd, name) or targetExists(target) then
            showMessage(action, "Already exists: " .. target)
            return
        end

        local status = 0
        if wantFolder then
            status = tonumber(os.mkdir(target)) or 0
        else
            status = tonumber(io.write("", target)) or 0
        end

        if status ~= 0 then
            report(action, status)
        else
            refresh()
        end
    end)
end

-- Multi-selection screen: check any number of entries, then delete, move or
-- copy them in one go.
local function openSelection()
    if cwd == "/" or cwd == "" then
        showMessage("Select", "Open a folder first.")
        return
    end

    local dir = cwd
    local list = graphics.new("list", "Select: " .. dir, "multiple")
    local deleteBtn = graphics.new("command", { label = "Delete", type = "screen", priority = 1 })
    local moveBtn = graphics.new("command", { label = "Move to...", type = "screen", priority = 1 })
    local copyBtn = graphics.new("command", { label = "Copy to...", type = "screen", priority = 2 })
    local backBtn = graphics.new("command", { label = "Back", type = "back", priority = 1 })

    local names = collectNames(dir)
    for i = 1, #names do
        local name = names[i]
        local full = join(dir, name)
        if string.sub(name, -1) ~= "/" and isDirectory(full) then name = name .. "/" end
        graphics.append(list, name)
    end

    local function pathsOf(...)
        local items = collect(...)
        local paths = {}
        for i = 1, #items do
            local name = items[i]
            if name ~= nil and name ~= "" then paths[#paths + 1] = trimSlash(join(dir, name)) end
        end
        return paths
    end

    graphics.addCommand(list, deleteBtn)
    graphics.addCommand(list, moveBtn)
    graphics.addCommand(list, copyBtn)
    graphics.addCommand(list, backBtn)
    graphics.handler(list, {
        [deleteBtn] = function(...)
            local paths = pathsOf(...)
            if #paths == 0 then
                showMessage("Delete", "Select at least one entry.", list)
                return
            end
            confirm("Delete", "Delete " .. #paths .. " item(s)?\n" .. describePaths(paths), function()
                local failure = 0
                for i = 1, #paths do
                    local status = removeTree(paths[i])
                    if status ~= 0 and failure == 0 then failure = status end
                end
                if failure ~= 0 then
                    report("Delete", failure)
                else
                    refresh()
                end
            end, list)
        end,
        [moveBtn] = function(...)
            transfer(pathsOf(...), "Move", list)
        end,
        [copyBtn] = function(...)
            transfer(pathsOf(...), "Copy", list)
        end,
        [backBtn] = function()
            os.setproc("screen", screen)
            graphics.display(screen)
        end
    })

    os.setproc("screen", list)
    graphics.display(list)
end

-- | Entry point ---------------------------------------------------------------

local function main()
    screen = graphics.new("list", ROOT_TITLE)

    local openCmd = graphics.new("command", { label = "Open", type = "ok", priority = 1 })
    local backCmd = graphics.new("command", { label = "Back", type = "back", priority = 1 })
    local quitCmd = graphics.new("command", { label = "Quit", type = "exit", priority = 1 })
    local newFolderCmd = graphics.new("command", { label = "New folder", type = "screen", priority = 2 })
    local newFileCmd = graphics.new("command", { label = "New file", type = "screen", priority = 2 })
    local renameCmd = graphics.new("command", { label = "Rename", type = "screen", priority = 2 })
    local deleteCmd = graphics.new("command", { label = "Delete", type = "screen", priority = 2 })
    local moveCmd = graphics.new("command", { label = "Move to...", type = "screen", priority = 2 })
    local copyCmd = graphics.new("command", { label = "Copy to...", type = "screen", priority = 3 })
    local runCmd = graphics.new("command", { label = "Run file as program", type = "screen", priority = 2 })
    local selectCmd = graphics.new("command", { label = "Select", type = "screen", priority = 2 })
    local refreshCmd = graphics.new("command", { label = "Refresh", type = "screen", priority = 3 })
    local switchCmd = graphics.new("command", { label = "Switch to...", type = "screen", priority = 3 })

    local start = nil
    if arg ~= nil then start = arg[1] end
    if start ~= nil and start ~= "" then
        start = trimSlash(start)
        if isDirectory(start) then
            populate(start)
        else
            local dir = parentOf(start)
            if dir ~= nil then populate(dir) else populate("/") end
        end
    else
        populate("/")
    end

    graphics.addCommand(screen, openCmd)
    graphics.addCommand(screen, backCmd)
    graphics.addCommand(screen, quitCmd)
    graphics.addCommand(screen, newFolderCmd)
    graphics.addCommand(screen, newFileCmd)
    graphics.addCommand(screen, renameCmd)
    graphics.addCommand(screen, deleteCmd)
    graphics.addCommand(screen, moveCmd)
    graphics.addCommand(screen, copyCmd)
    graphics.addCommand(screen, runCmd)
    graphics.addCommand(screen, selectCmd)
    graphics.addCommand(screen, refreshCmd)
    graphics.addCommand(screen, switchCmd)

    -- In /bin, List.SELECT_COMMAND (fire) executes the selected program
    -- directly with live output instead of opening it in nano; folders and
    -- ".." still navigate normally.
    local function activate(item)
        if cwd == "/bin" and item ~= nil and item ~= ".." and item ~= "" and
                string.sub(item, -1) ~= "/" and not isDirectory(join(cwd, item)) then
            runProgram(item)
        else
            navigate(item)
        end
    end

    graphics.handler(screen, {
        [openCmd] = navigate,
        [graphics.fire] = activate,
        [backCmd] = goUp,
        [quitCmd] = function() os.exit() end,
        [switchCmd] = graphics.taskmngr,
        [refreshCmd] = function() refresh() end,
        [newFolderCmd] = function() createEntry(true) end,
        [newFileCmd] = function() createEntry(false) end,
        [renameCmd] = renameOne,
        [deleteCmd] = deleteOne,
        [moveCmd] = function(item) transferOne(item, "Move") end,
        [copyCmd] = function(item) transferOne(item, "Copy") end,
        [runCmd] = runProgram,
        [selectCmd] = function() openSelection() end,
    })

    os.setproc("screen", screen)
    graphics.display(screen)
end

if EXPLORER_AS_MODULE then
    return {
        trimSlash = trimSlash,
        join = join,
        baseName = baseName,
        parentOf = parentOf,
        isDirectory = isDirectory,
        pathExists = pathExists,
        childExists = childExists,
        resolvePath = resolvePath,
        isInside = isInside,
        collectNames = collectNames,
        collect = collect,
        removeTree = removeTree,
        copyTree = copyTree,
        movePath = movePath,
        statusMessage = statusMessage
    }
end

main()
