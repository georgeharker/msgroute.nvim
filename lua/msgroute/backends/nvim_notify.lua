-- rcarriga/nvim-notify. View opts: timeout, render, stages, any notify opts
-- via `notify = {...}`.

local Backend = require("msgroute.backend").Backend

---@class msgroute.backends.NvimNotify: msgroute.Backend
---@field records table<integer|string, table>
local NvimNotify = Backend:extend("nvim_notify")

function NvimNotify:init()
    self.records = {}
end

function NvimNotify:available()
    return (pcall(require, "notify"))
end

---@param msg msgroute.Message
---@param extra? table
function NvimNotify:send(msg, extra)
    local notify = require("notify")
    local o = vim.tbl_extend("force", self.opts.notify or {}, msg.opts, { title = msg.title }, extra or {})
    o.id = nil
    local t = self:timeout(msg, -1)
    if t ~= -1 and o.timeout == nil then
        o.timeout = t
    end
    local ok, rec = pcall(notify, msg.text, msg.level, o)
    if not ok and o.replace then
        -- the replaced notification was already closed
        o.replace = nil
        rec = notify(msg.text, msg.level, o)
    elseif not ok then
        error(rec, 0)
    end
    return rec
end

---@param msg msgroute.Message
function NvimNotify:notify(msg)
    local key = msg.id
    local rec = self:send(msg, key ~= nil and { replace = self.records[key] } or nil)
    if key ~= nil then
        self.records[key] = rec
    end
end

---@param msg msgroute.Message
function NvimNotify:progress(msg)
    local done = msg.progress and msg.progress.done
    local rec = self:send(msg, {
        replace = self.records[msg.id],
        icon = done and "" or "",
        hide_from_history = not done,
        timeout = done and self:timeout(msg, 2000) or false,
    })
    self.records[msg.id] = not done and rec or nil
end

return NvimNotify
