-- msgroute's own stacked toasts (see msgroute.stack). View opts:
--   stack    name of a stack (corner) in config stack.stacks, default "top_right"
--   style    style name or table (with optional `base`), default "card"
--   timeout  ms, or false to keep until dismissed (default 3000)
--   keep     fun(msg): boolean, keep the toast past its timeout while true
--   icons    per-level icons ({ Error = "..." }, strings or fun(msg))
--   history  false to leave this view's toasts out of the history

local Backend = require("msgroute.backend").Backend

---@class msgroute.backends.Stack: msgroute.Backend
local Stack = Backend:extend("stack")

function Stack:available()
    return true
end

---@param msg msgroute.Message
---@param extra? table
function Stack:opts_for(msg, extra)
    local o = vim.tbl_extend("force", self.opts, msg.opts, extra or {})
    o.timeout = self:timeout(msg, 3000)
    if extra and extra.timeout ~= nil then
        o.timeout = extra.timeout
    end
    return o
end

---@param msg msgroute.Message
function Stack:notify(msg)
    require("msgroute.stack").show(msg, self:opts_for(msg))
end

---@param msg msgroute.Message
function Stack:progress(msg)
    local p = msg.progress or {}
    local done = msg.progress == nil or p.done
    local parts = {}
    if p.percent and not done then
        parts[#parts + 1] = ("%d%%"):format(p.percent)
    end
    parts[#parts + 1] = p.message ~= nil and p.message ~= "" and p.message or msg.text
    if p.source then
        parts[#parts + 1] = "(" .. p.source .. ")"
    end
    local shown = setmetatable({
        text = table.concat(parts, " "),
        title = p.title or msg.title,
    }, { __index = msg })
    require("msgroute.stack").show(
        shown,
        self:opts_for(msg, {
            icon = done and (self.opts.done_icon or "\u{f00c} ") or (self.opts.running_icon or "\u{f110} "),
            timeout = done and self:timeout(msg, 2000) or false,
            history = done, -- only the outcome, not every update
        })
    )
end

return Stack
