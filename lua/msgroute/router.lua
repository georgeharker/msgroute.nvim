local config = require("msgroute.config")
local registry = require("msgroute.backend")

local M = {}

---@type table<string, msgroute.Backend|false>
local instances = {}

--- Resolve a view name to a backend instance (first available in its chain).
---@param name string
---@return msgroute.Backend?
function M.view(name)
    local inst = instances[name]
    if inst and inst:available() then
        return inst
    end
    local view = config.options.views[name]
    if not view then
        return nil
    end
    local chain = type(view.backend) == "table" and view.backend or { view.backend }
    local vopts = vim.deepcopy(view)
    vopts.backend = nil
    for _, bname in ipairs(chain) do
        local cls = registry.get(bname)
        if cls then
            local b = cls:new(vopts)
            if b:available() then
                instances[name] = b
                return b
            end
        end
    end
end

function M.reset()
    instances = {}
end

---@param msg msgroute.Message
---@return {view: string, opts?: table}[]
function M.match(msg)
    local out = {}
    for _, r in ipairs(config.options.routes) do
        if r.filter == nil or r.filter(msg) then
            local v = r.view
            if type(v) == "function" then
                v = v(msg)
            end
            if v then
                out[#out + 1] = { view = v, opts = r.opts }
                if not r.continue then
                    return out
                end
            end
        end
    end
    if #out == 0 then
        local d = config.options.defaults[msg.event]
        if d then
            out[1] = { view = d }
        end
    end
    return out
end

---@param msg msgroute.Message
local function emit_progress(msg)
    local p = msg.progress
    if not (p and config.options.progress.emit_event) or p.emitted then
        return
    end
    pcall(vim.api.nvim_exec_autocmds, "Progress", {
        pattern = p.source or "",
        modeline = false,
        data = {
            id = msg.id,
            text = msg.text,
            title = p.title,
            source = p.source,
            status = p.status,
            percent = p.percent,
        },
    })
end

---@param b msgroute.Backend
---@param msg msgroute.Message
local function show(b, msg)
    local ok, err = pcall(b.show, b, msg)
    if not ok then
        vim.schedule(function()
            vim.api.nvim_echo(
                { { ("msgroute[%s]: %s"):format(b.name, err), "ErrorMsg" } },
                true,
                {}
            )
        end)
    end
end

--- Route a message to its views.
---@param msg msgroute.Message
---@return boolean handled false when no route/default matched (caller should fall back)
function M.dispatch(msg)
    local matches = M.match(msg)
    if #matches == 0 then
        return false
    end
    local handled = false
    for _, m in ipairs(matches) do
        local b = M.view(m.view)
        if b then
            handled = true
            local vmsg = msg
            if m.opts then
                vmsg = msg:copy()
                vmsg.opts = vim.tbl_extend("force", vmsg.opts, m.opts)
            end
            -- Inside ui2's msg_show callback or a fast event only ui2 (which
            -- re-enters ui2 synchronously) may run inline; others are deferred.
            if (msg.raw and not b.sync) or vim.in_fast_event() then
                vim.schedule(function()
                    show(b, vmsg)
                end)
            else
                show(b, vmsg)
            end
        end
    end
    if msg.event == "progress" then
        if vim.in_fast_event() then
            vim.schedule(function()
                emit_progress(msg)
            end)
        else
            emit_progress(msg)
        end
    end
    return handled
end

return M
