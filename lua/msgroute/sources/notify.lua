-- Replace vim.notify. Unrouted notifications fall through to the vim.notify
-- that was installed before us (e.g. snacks' or nvim-notify's).

local Message = require("msgroute.message")
local router = require("msgroute.router")

local M = {}

---@type fun(msg: string, level?: integer, opts?: table)?
M.orig = nil

---@param text any
---@param level? integer|string
---@param opts? table
function M.notify(text, level, opts)
    opts = opts or {}
    if type(level) == "string" then
        level = vim.log.levels[level:upper()]
    end
    local msg = Message.new({
        event = "notify",
        kind = "notify",
        text = type(text) == "string" and text or vim.inspect(text),
        level = level or vim.log.levels.INFO,
        title = opts.title,
        id = opts.id,
        opts = opts,
    })
    if not router.dispatch(msg) and M.orig then
        return M.orig(text, level, opts)
    end
end

--- The original vim.notify, bypassing routing.
function M.raw(...)
    return (M.orig or vim.notify)(...)
end

---@return boolean
function M.active()
    return vim.notify == M.notify
end

function M.attach()
    if vim.notify ~= M.notify then
        M.orig = vim.notify
        vim.notify = M.notify
    end
end

function M.detach()
    if vim.notify == M.notify and M.orig then
        vim.notify = M.orig
    end
end

return M
