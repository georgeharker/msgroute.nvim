-- LspProgress -> progress messages.

local Message = require("msgroute.message")
local router = require("msgroute.router")

local M = {}

local group ---@type integer?

---@type table<string, {title?: string, last: integer}>
local tasks = {}

---@param ev {data: {client_id: integer, params: lsp.ProgressParams}}
---@param throttle integer
local function on_progress(ev, throttle)
    local data = ev.data or {}
    local params = data.params or {}
    local value = params.value
    if type(value) ~= "table" or not value.kind then
        return
    end
    local client = vim.lsp.get_client_by_id(data.client_id)
    local name = client and client.name or ("lsp:" .. tostring(data.client_id))
    local key = ("%s:%s"):format(data.client_id, tostring(params.token))

    local task = tasks[key] or { last = 0 }
    tasks[key] = task
    if value.kind == "begin" then
        task.title = value.title
    end

    local done = value.kind == "end"
    local now = vim.uv.now()
    if value.kind == "report" and now - task.last < throttle then
        return
    end
    task.last = now

    local pct = done and 100 or value.percentage
    local parts = {}
    parts[#parts + 1] = task.title
    parts[#parts + 1] = value.message
    local text = table.concat(vim.tbl_filter(function(s)
        return s ~= nil and s ~= ""
    end, parts), " ")
    if pct and not done then
        text = ("%s (%d%%)"):format(text, pct)
    elseif done and text == "" then
        text = "done"
    end

    if done then
        tasks[key] = nil
    end

    router.dispatch(Message.new({
        event = "progress",
        kind = "lsp",
        id = "msgroute.lsp." .. key,
        text = text,
        title = name,
        level = vim.log.levels.INFO,
        history = false,
        progress = {
            status = done and "success" or "running",
            percent = pct,
            source = name,
            title = task.title,
            message = value.message,
            done = done,
        },
    }))
end

---@param opts {throttle?: integer}
function M.attach(opts)
    local throttle = opts.throttle or 100
    group = vim.api.nvim_create_augroup("msgroute.lsp_progress", { clear = true })
    vim.api.nvim_create_autocmd("LspProgress", {
        group = group,
        callback = function(ev)
            on_progress(ev, throttle)
        end,
    })
end

function M.detach()
    if group then
        vim.api.nvim_del_augroup_by_id(group)
        group = nil
    end
    tasks = {}
end

---@return boolean
function M.active()
    return group ~= nil
end

return M
