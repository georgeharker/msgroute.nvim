-- folke/snacks.nvim notifier.
-- View opts: timeout, style ("compact"|"fancy"|"minimal"|fun), any other
-- snacks.notifier.Notif.opts via `notify = {...}`.

local Backend = require("msgroute.backend").Backend

---@class msgroute.backends.Snacks: msgroute.Backend
local Snacks = Backend:extend("snacks")

local spinner = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

function Snacks:available()
    return (pcall(require, "snacks.notifier"))
end

---@param msg msgroute.Message
---@param extra? table
---@return table
function Snacks:opts_for(msg, extra)
    local o = vim.tbl_extend("force", self.opts.notify or {}, msg.opts, {
        title = msg.title,
        id = msg.id,
        style = msg.opts.style or self.opts.style,
    }, extra or {})
    local t = self:timeout(msg, -1)
    if t ~= -1 then
        o.timeout = t
    end
    return o
end

---@param msg msgroute.Message
function Snacks:notify(msg)
    require("snacks.notifier").notify(msg.text, msg.level, self:opts_for(msg))
end

---@param msg msgroute.Message
function Snacks:progress(msg)
    local done = msg.progress and msg.progress.done
    local icon = done and " " or spinner[math.floor(vim.uv.hrtime() / (1e6 * 80)) % #spinner + 1]
    require("snacks.notifier").notify(
        msg.text,
        msg.level,
        self:opts_for(msg, {
            icon = icon,
            -- running: stay up (bounded, in case "end" never arrives)
            timeout = done and self:timeout(msg, 2000) or (self.opts.progress_timeout or 60000),
            history = done,
        })
    )
end

return Snacks
