-- Plain nvim_echo. Works with or without ui2; the ui2 backend extends it.

local Backend = require("msgroute.backend").Backend
local levels = vim.log.levels

---@class msgroute.backends.Echo: msgroute.Backend
local Echo = Backend:extend("echo")

local level_hl = {
    [levels.ERROR] = "ErrorMsg",
    [levels.WARN] = "WarningMsg",
}

---@param msg msgroute.Message
---@return table chunks for nvim_echo
function Echo:chunks(msg)
    if msg.chunks then
        local out = {}
        for _, c in ipairs(msg.chunks) do
            out[#out + 1] = { c[2], c[3] }
        end
        return out
    end
    local out = {}
    if msg.title and msg.title ~= "" then
        out[#out + 1] = { msg.title .. ": ", msg.event == "progress" and "Comment" or "Title" }
    end
    if msg.progress then
        local icon = msg.progress.done and (self.opts.done_icon or "✓ ") or (self.opts.running_icon or "")
        if icon ~= "" then
            out[#out + 1] = { icon, msg.progress.done and "DiagnosticOk" or "Comment" }
        end
    end
    out[#out + 1] = { msg.text, level_hl[msg.level] }
    return out
end

--- Chunks for an nvim_echo(kind="progress") message. Nvim itself renders
--- "<title>: <percent>% " before these, so only the detail and source go here.
---@param msg msgroute.Message
---@return table
function Echo:progress_chunks(msg)
    local p = msg.progress or {}
    local out = {}
    if p.done then
        out[#out + 1] = { self.opts.done_icon or "✓", "DiagnosticOk" }
    elseif p.message and p.message ~= "" then
        out[#out + 1] = { p.message }
    end
    if p.source then
        out[#out + 1] = { (#out > 0 and "  " or "") .. p.source, "Comment" }
    end
    if #out == 0 then
        out[1] = { msg.text }
    end
    return out
end

---@param msg msgroute.Message
---@return integer|string id used for nvim_echo
function Echo:echo_id(msg)
    if msg.id == nil then
        return nil
    end
    return type(msg.id) == "string" and msg.id or ("msgroute." .. tostring(msg.id))
end

---@param msg msgroute.Message
---@param extra? table nvim_echo opts
function Echo:echo(msg, extra)
    local opts = vim.tbl_extend("force", { id = self:echo_id(msg) }, extra or {})
    local chunks = opts.kind == "progress" and self:progress_chunks(msg) or self:chunks(msg)
    return vim.api.nvim_echo(chunks, msg.history, opts)
end

---@param msg msgroute.Message
function Echo:notify(msg)
    self:echo(msg)
end

---@param msg msgroute.Message
---@return table nvim_echo opts for a progress-message
function Echo:progress_opts(msg)
    local p = msg.progress or {}
    return {
        kind = "progress",
        status = p.status,
        percent = p.percent,
        source = p.source,
        title = p.title,
    }
end

---@param msg msgroute.Message
function Echo:progress(msg)
    self:echo(msg, self:progress_opts(msg))
    if msg.progress then
        msg.progress.emitted = true -- nvim_echo(kind="progress") fired |Progress|
    end
end

return Echo
