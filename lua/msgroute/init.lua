-- msgroute.nvim: route vim.notify, ui2 messages and LSP progress to views
-- (snacks / nvim-notify / mini.notify toasts, ui2 msg/pager/cmd windows).

local config = require("msgroute.config")
local registry = require("msgroute.backend")

local M = {}

M.Backend = registry.Backend
M.Message = require("msgroute.message")
M.filters = require("msgroute.filters")

local function attach_sources()
    local s = config.options.sources
    if s.notify then
        require("msgroute.sources.notify").attach()
    end
    if s.msg_show then
        require("msgroute.sources.msg_show").attach()
    end
end

---@param opts? msgroute.Config|table
function M.setup(opts)
    config.setup(opts)
    require("msgroute.router").reset()
    require("msgroute.log").set_size(config.options.log.size)

    vim.api.nvim_create_user_command("MsgRoute", function(cmd)
        local sub = cmd.fargs[1] or "log"
        if sub == "log" then
            require("msgroute.log").open()
        elseif sub == "history" then
            require("msgroute.stack").show_history()
        elseif sub == "clear" then
            require("msgroute.log").clear()
        else
            vim.api.nvim_echo({ { "MsgRoute: unknown subcommand " .. sub, "ErrorMsg" } }, false, {})
        end
    end, {
        nargs = "?",
        complete = function()
            return { "log", "history", "clear" }
        end,
        desc = "msgroute: show / clear the routing log",
    })

    attach_sources()
    local lsp = config.options.sources.lsp_progress
    if lsp == true or (type(lsp) == "table" and lsp.enabled ~= false) then
        require("msgroute.sources.lsp_progress").attach(type(lsp) == "table" and lsp or {})
    end

    -- ui2 may be enabled, and other plugins may replace vim.notify, after
    -- setup(); re-attach once startup settles.
    local group = vim.api.nvim_create_augroup("msgroute", { clear = true })
    vim.api.nvim_create_autocmd({ "UIEnter", "VimEnter" }, {
        group = group,
        once = true,
        callback = function()
            vim.schedule(attach_sources)
        end,
    })
end

--- Register a backend class (see msgroute.Backend).
---@param name string
---@param cls msgroute.Backend
function M.register_backend(name, cls)
    registry.register(name, cls)
    require("msgroute.router").reset()
end

--- Route a message programmatically.
---@param fields table msgroute.Message fields (event defaults to "notify")
---@return boolean handled
function M.route(fields)
    fields.event = fields.event or "notify"
    fields.kind = fields.kind or fields.event
    return require("msgroute.router").dispatch(M.Message.new(fields))
end

--- Show a message in a specific view, bypassing routes.
---@param view string
---@param fields table msgroute.Message fields
function M.show(view, fields)
    fields.event = fields.event or "notify"
    fields.kind = fields.kind or fields.event
    local b = require("msgroute.router").view(view)
    if not b then
        error(("msgroute: view %s has no available backend"):format(view))
    end
    b:show(M.Message.new(fields))
end

--- Close the stack backend's toasts: all of them, or one stack's.
---@param stack? string
function M.dismiss(stack)
    if package.loaded["msgroute.stack"] then
        require("msgroute.stack").dismiss(stack)
    end
end

--- Toggle the stack backend's notification history window.
function M.history()
    require("msgroute.stack").show_history()
end

--- Remove all hooks.
function M.disable()
    require("msgroute.sources.notify").detach()
    require("msgroute.sources.msg_show").detach()
    require("msgroute.sources.lsp_progress").detach()
    pcall(vim.api.nvim_del_augroup_by_name, "msgroute")
end

return M
