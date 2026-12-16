local config = require("msgroute.config")
local registry = require("msgroute.backend")
local log = require("msgroute.log")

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
    reported = {}
end

---@type table<msgroute.Route, true>
local reported = {}

--- A throwing filter/view function is treated as "no match" and reported
--- once per route. Reported with nvim_echo (scheduled), never vim.notify,
--- so a broken route can't recurse through msgroute.
---@param i integer
---@param r msgroute.Route
---@param what string
---@param err any
local function route_error(i, r, what, err)
    if reported[r] then
        return
    end
    reported[r] = true
    vim.schedule(function()
        vim.api.nvim_echo({
            { ("msgroute: route %d %s failed (route disabled until setup()): %s"):format(i, what, err), "ErrorMsg" },
        }, true, {})
    end)
end

---@param i integer
---@param r msgroute.Route
---@param msg msgroute.Message
---@return string? view
local function eval_route(i, r, msg)
    if reported[r] then
        return nil
    end
    if r.filter ~= nil then
        local ok, res = pcall(r.filter, msg)
        if not ok then
            return route_error(i, r, "filter", res)
        end
        if not res then
            return nil
        end
    end
    local v = r.view
    if type(v) == "function" then
        local ok, res = pcall(v, msg)
        if not ok then
            return route_error(i, r, "view function", res)
        end
        v = res
    end
    return v
end

---@param msg msgroute.Message
---@return {view: string, opts?: table, route?: integer}[]
function M.match(msg)
    local out = {}
    for i, r in ipairs(config.options.routes) do
        local v = eval_route(i, r, msg)
        if v then
            out[#out + 1] = { view = v, opts = r.opts, route = i }
            if not r.continue then
                return out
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
        log.add(msg, "unrouted", {})
        return false
    end
    local handled = false
    local shown, routes = {}, {}
    for _, m in ipairs(matches) do
        routes[#routes + 1] = m.route and ("route " .. m.route) or "default"
        local b = M.view(m.view)
        if not b then
            shown[#shown + 1] = m.view .. "(unavailable)"
        end
        if b then
            handled = true
            shown[#shown + 1] = m.view .. ":" .. b.name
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
    log.add(msg, table.concat(routes, ","), shown)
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
