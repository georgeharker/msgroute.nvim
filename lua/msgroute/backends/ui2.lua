-- ui2 windows: opts.target = "msg" (ephemeral, bottom right) | "pager" | "cmd".
-- Messages from ui2 itself are re-rendered in the chosen target; others are
-- nvim_echo'ed and steered to the target when they come back through msg_show.

local Echo = require("msgroute.backends.echo")
local msg_show = require("msgroute.sources.msg_show")

---@class msgroute.backends.UI2: msgroute.backends.Echo
local UI2 = Echo:extend("ui2")
UI2.sync = true

local counter = 0

function UI2:available()
    local ok, ui = pcall(require, "vim._core.ui2")
    return ok and ui.msg ~= nil
end

---@return string
function UI2:target()
    return self.opts.target or "msg"
end

---@param msg msgroute.Message
function UI2:echo_id(msg)
    local id = Echo.echo_id(self, msg)
    if id == nil then
        counter = counter + 1
        id = "msgroute.ui2." .. counter
    end
    return id
end

---@param msg msgroute.Message
---@param extra? table
---@param keep? boolean
function UI2:steer(msg, extra, keep)
    local opts = vim.tbl_extend("force", { id = self:echo_id(msg) }, extra or {})
    if msg_show.active() then
        msg_show.expect(opts.id, self:target(), keep)
    end
    local chunks = opts.kind == "progress" and self:progress_chunks(msg) or self:chunks(msg)
    vim.api.nvim_echo(chunks, msg.history, opts)
end

---@param msg msgroute.Message
function UI2:notify(msg)
    if msg.raw then
        return msg_show.passthrough(msg.raw, self:target())
    end
    self:steer(msg)
end

---@param msg msgroute.Message
function UI2:progress(msg)
    if msg.raw then
        return msg_show.passthrough(msg.raw, self:target())
    end
    local done = msg.progress == nil or msg.progress.done
    self:steer(msg, self:progress_opts(msg), not done)
    if msg.progress then
        msg.progress.emitted = true
    end
end

return UI2
