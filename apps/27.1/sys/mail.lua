#!/bin/lua

-- Local mail reader and composer. Mailboxes live at /var/mail/<user>.
-- Usage: mail [-l] [-q] [-v] [-r [N]] [-d N] [-s SUBJECT] [user] [file]

os.setproc("name", "mail")

local function current_user()
    local name = os.scope()["USER"]
    if type(name) ~= "string" then name = java.midlet.username end
    return name
end

local function mailbox(user)
    return "/var/mail/" .. user
end

local function list_users()
    local entries = io.dirs("/var/mail/")
    local names = {}
    if type(entries) == "table" then
        for _, name in pairs(entries) do
            if type(name) == "string" and name ~= "" and name ~= ".." then
                names[#names + 1] = name
            end
        end
    end
    table.sort(names)
    return names
end

local function split_mailbox(content)
    local messages = {}
    local current = nil
    local lines = string.split(content or "", "\n")
    for _, line in ipairs(lines) do
        if string.startswith(line, "From ") then
            if current then messages[#messages + 1] = table.concat(current, "\n") end
            current = { line }
        elseif current then
            current[#current + 1] = line
        end
    end
    if current then messages[#messages + 1] = table.concat(current, "\n") end
    return messages
end

local function header_of(message, name)
    local lines = string.split(message, "\n")
    for _, line in ipairs(lines) do
        if line == "" then break end
        if string.startswith(line, name .. ": ") then
            return string.sub(line, #name + 3)
        end
    end
    return ""
end

local function append_mail(user, subject, body)
    local text = "From " .. current_user() .. " local\n"
    if subject and subject ~= "" then text = text .. "Subject: " .. subject .. "\n" end
    text = text .. "\n" .. (body or "") .. "\n"
    return io.write(text, mailbox(user), "a")
end

local function deliver(to, subj, body, after)
    to = string.trim(to or "")
    if to == "" then
        graphics.display(graphics.new("alert", "Mail", "Recipient required"))
        return
    end
    if os.getuid(to) == -1 then
        graphics.display(graphics.new("alert", "Mail", "Unknown user: " .. to))
        return
    end
    local status = append_mail(to, subj, body)
    if status ~= 0 then
        graphics.display(graphics.new("alert", "Mail", "Delivery failed"))
        return
    end
    graphics.display(graphics.new("alert", "Mail", "Sent to " .. to))
    graphics.display(after)
end

local function compose_screen(initial_to, initial_subject, initial_body, after)
    local screen = graphics.new("screen", "New Mail")
    local send = graphics.new("command", { label = "Send", type = "ok", priority = 1 })
    local cancel = graphics.new("command", { label = "Cancel", type = "back", priority = 1 })
    graphics.append(screen, { type = "field", label = "To", value = initial_to or "", length = 64 })
    graphics.append(screen, { type = "field", label = "Subject", value = initial_subject or "", length = 128 })
    graphics.append(screen, { type = "field", label = "Body", value = initial_body or "", length = 4096 })
    graphics.addCommand(screen, cancel)
    graphics.addCommand(screen, send)
    graphics.handler(screen, {
        [cancel] = function () graphics.display(after) end,
        [send] = function (to, subj, body) deliver(to, subj, body, after) end
    })
    graphics.display(screen)
end

local list = false
local queue = false
local verbose = false
local read_index = nil
local delete_index = nil
local subject = nil
local target = nil
local source = nil
local i = 1

while i <= #arg do
    local a = tostring(arg[i])
    if a == "-l" or a == "--list" then
        list = true
    elseif a == "-q" or a == "--queue" then
        queue = true
    elseif a == "-v" or a == "--verbose" then
        verbose = true
    elseif a == "-r" or a == "--read" then
        read_index = tonumber(arg[i + 1])
        if read_index then i = i + 1 else read_index = -1 end
    elseif a == "-d" or a == "--delete" then
        delete_index = tonumber(arg[i + 1])
        if not delete_index then
            print("mail: -d requires a message number")
            os.exit(2)
        end
        i = i + 1
    elseif a == "-s" and arg[i + 1] then
        subject = tostring(arg[i + 1])
        i = i + 1
    elseif a == "-h" or a == "--help" then
        print("Usage: mail [-l] [-q] [-v] [-r [N]] [-d N] [-s SUBJECT] [user] [file]")
        os.exit(0)
    elseif string.startswith(a, "-") and string.len(a) > 1 then
        print("mail: invalid option -- " .. string.sub(a, 2))
        os.exit(2)
    elseif not target then
        target = a
    elseif not source then
        source = a
    else
        print("mail: too many arguments")
        os.exit(2)
    end
    i = i + 1
end

if list or queue then
    -- Listing mailboxes and queue counts reveals other users' mail activity;
    -- restrict those administrative views to root.
    if os.getuid() ~= 0 then
        print("mail: permission denied")
        os.exit(1)
    end
end

if list then
    local users = list_users()
    if #users == 0 then
        print("No mailboxes")
    else
        for _, u in ipairs(users) do print(u) end
    end
    os.exit(0)
end

if queue then
    local users = list_users()
    local total = 0
    if #users == 0 then
        print("Mail queue is empty")
    else
        print("USER                 MESSAGES")
        for _, u in ipairs(users) do
            local n = #split_mailbox(io.read(mailbox(u)) or "")
            total = total + n
            print(string.sub(u .. "                    ", 1, 20) .. " " .. n)
        end
        print("Total: " .. total .. " message(s) in " .. #users .. " mailbox(es)")
    end
    os.exit(0)
end

if subject then
    if not target then
        print("mail: -s requires a recipient")
        os.exit(2)
    end
    if os.getuid(target) == -1 then
        print("mail: unknown user: " .. target)
        os.exit(1)
    end
    local body = source and (io.read(source) or "") or (io.read() or "")
    if body == "" then
        print("mail: empty message")
        os.exit(1)
    end
    local status = append_mail(target, subject, body)
    if status ~= 0 then
        print("mail: cannot deliver to " .. target .. " (status " .. tostring(status) .. ")")
        os.exit(1)
    end
    print("mail: message sent to " .. target)
    os.exit(0)
end

local user = target or current_user()
if os.getuid(user) == -1 then
    print("mail: unknown user: " .. user)
    os.exit(1)
end

local me = current_user()
if os.getuid() ~= 0 and user ~= me then
    print("mail: permission denied")
    os.exit(1)
end

local path = mailbox(user)
local content = io.read(path) or ""
local messages = split_mailbox(content)

if delete_index then
    if #messages == 0 then
        print("No mail for " .. user)
        os.exit(1)
    end
    if delete_index < 1 or delete_index > #messages then
        print("mail: message " .. delete_index .. ": out of range (1-" .. #messages .. ")")
        os.exit(1)
    end
    local kept = {}
    for j, msg in ipairs(messages) do
        if j ~= delete_index then kept[#kept + 1] = msg end
    end
    if #kept == 0 then
        os.remove(path)
    else
        local status = io.write(table.concat(kept, "\n") .. "\n", path)
        if status ~= 0 then
            print("mail: cannot update " .. path .. " (status " .. tostring(status) .. ")")
            os.exit(1)
        end
    end
    print("Deleted message " .. delete_index .. " from " .. user)
    os.exit(0)
end

if read_index then
    local index = read_index
    if index == -1 or index == 0 then index = #messages end
    if index < 1 or index > #messages then
        print("No mail for " .. user)
        os.exit(1)
    end
    print(messages[index])
    os.exit(0)
end

if verbose then
    if content == "" then
        print("No mail for " .. user)
    else
        print(content)
    end
    os.exit(0)
end

if content == "" then
    graphics.display(graphics.new("alert", "Mail", "No mail for " .. user))
    os.exit(0)
end

local previous = graphics.getCurrent()
local editor = graphics.new("edit", "Mail - " .. user .. " (" .. #messages .. ")")
graphics.SetText(editor, content)

local back = graphics.new("command", { label = "Back", type = "back", priority = 1 })
local reply = graphics.new("command", { label = "Reply", type = "screen", priority = 1 })
local delete = graphics.new("command", { label = "Delete", type = "screen", priority = 2 })
local compose = graphics.new("command", { label = "New", type = "screen", priority = 2 })

graphics.addCommand(editor, back)
graphics.addCommand(editor, reply)
graphics.addCommand(editor, delete)
graphics.addCommand(editor, compose)

local function finish()
    graphics.display(previous)
    os.exit(0)
end

graphics.handler(editor, {
    [back] = finish,
    [reply] = function ()
        local from = ""
        local subj = "Re: mail"
        for _, msg in ipairs(messages) do
            local from_line = string.sub(msg, 1, 128)
            if string.startswith(from_line, "From ") then
                from = string.trim(string.sub(from_line, 6))
            end
            local s = header_of(msg, "Subject")
            if s ~= "" then subj = "Re: " .. s end
        end
        if from == "" then from = user end
        compose_screen(from, subj, "", editor)
    end,
    [delete] = function ()
        local quest = graphics.new("alert", "Mail", "Delete message " .. #messages .. " for " .. user .. "?")
        local yes = graphics.new("command", { label = "Yes", type = "ok", priority = 1 })
        local no = graphics.new("command", { label = "No", type = "back", priority = 1 })
        graphics.addCommand(quest, yes)
        graphics.addCommand(quest, no)
        graphics.handler(quest, {
            [yes] = function ()
                local kept = {}
                for j, msg in ipairs(messages) do
                    if j ~= #messages then kept[#kept + 1] = msg end
                end
                if #kept == 0 then os.remove(path)
                else io.write(table.concat(kept, "\n") .. "\n", path) end
                finish()
            end,
            [no] = function () graphics.display(editor) end
        })
        graphics.display(quest)
    end,
    [compose] = function () compose_screen("", "", "", editor) end
})

graphics.display(editor)
