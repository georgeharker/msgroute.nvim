-- Ring buffer of recent messages and where they were routed, for writing
-- filters: `:MsgRoute log` shows event / kind / level / title / route / view.

local Message = require("msgroute.message")

local M = {}

local size = 200
---@type {time: string, event: string, kind: string, level: string, title?: string, text: string, route: string, views: string}[]
local entries = {}
local head = 0

---@param n integer
function M.set_size(n)
    size = math.max(n, 1)
    M.clear()
end

function M.clear()
    entries, head = {}, 0
end

---@param msg msgroute.Message
---@param route string  "route 3", "default", "passthrough kind", "unrouted", ...
---@param views string[]
function M.add(msg, route, views)
    head = head % size + 1
    entries[head] = {
        time = os.date("%H:%M:%S") --[[@as string]],
        event = msg.event,
        kind = (msg.kind == nil or msg.kind == "") and '""' or tostring(msg.kind),
        level = Message.level_name(msg.level),
        title = msg.title,
        text = msg.text,
        route = route,
        views = #views > 0 and table.concat(views, ",") or "-",
    }
end

---@return table[] oldest first
function M.get()
    local out = {}
    for i = 1, size do
        local e = entries[(head + i - 1) % size + 1]
        if e then
            out[#out + 1] = e
        end
    end
    return out
end

---@return string[]
function M.lines()
    local lines = {
        "# msgroute log (oldest first). Columns: time event kind level route -> view [title] text",
        "",
    }
    for _, e in ipairs(M.get()) do
        local text = e.text:gsub("\n", "\\n")
        if #text > 120 then
            text = text:sub(1, 117) .. "..."
        end
        lines[#lines + 1] = ("%s  %-8s %-12s %-5s %-16s -> %-8s %s%s"):format(
            e.time,
            e.event,
            e.kind,
            e.level,
            e.route,
            e.views,
            e.title and ("[" .. e.title .. "] ") or "",
            text
        )
    end
    return lines
end

--- Open the log in a scratch split (q closes it).
function M.open()
    vim.cmd("botright new")
    local buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.api.nvim_buf_set_name(buf, "msgroute://log")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, M.lines())
    vim.bo[buf].modifiable = false
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true })
    vim.cmd("normal! G")
end

return M
