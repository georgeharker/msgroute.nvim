---@class msgroute.View
---@field backend string|string[]  backend name, or a fallback chain (first available wins)
---@field [string] any             backend options (target, timeout, ...)

---@class msgroute.Route
---@field filter? msgroute.Filter    nil matches everything
---@field view string|fun(msg: msgroute.Message): string?  view name; a function may return nil to skip this route
---@field opts? table                merged into msg.opts for this route (e.g. { timeout = 1000 })
---@field continue? boolean          keep evaluating later routes after a match (show in several views)

---@class msgroute.Config
local defaults = {
    sources = {
        -- replace vim.notify
        notify = true,
        -- hook ui2's msg_show (requires require("vim._core.ui2").enable())
        msg_show = true,
        -- LspProgress -> progress messages
        lsp_progress = {
            enabled = true,
            throttle = 100, -- ms between "report" updates per token
        },
    },

    ---@type table<string, msgroute.View>
    views = {
        -- stacked notifications
        toast = { backend = { "snacks", "nvim_notify", "mini_notify", "ui2" } },
        -- small ephemeral messages (ui2's msg window, bottom right)
        mini = { backend = { "ui2", "mini_notify", "snacks", "nvim_notify" }, target = "msg" },
        -- ui2 pager (scrollable, also :messages)
        pager = { backend = "ui2", target = "pager" },
        -- ui2 cmdline area
        cmd = { backend = "ui2", target = "cmd" },
        -- msgroute's own stacked toasts (see `stack` below)
        stack = { backend = "stack", stack = "top_right", style = "card" },
        stack_mini = { backend = "stack", stack = "bottom_right", style = "line", timeout = 2000 },
        -- drop the message
        skip = { backend = "skip" },
    },

    --- Routes are evaluated in order, first match wins (unless continue=true).
    ---@type msgroute.Route[]
    routes = {},

    --- View used when no route matches, per event. nil = leave the message
    --- to its original handler (vim.notify / ui2).
    ---@type table<msgroute.Event, string?>
    defaults = {
        notify = "toast",
        progress = "mini",
        msg_show = nil,
    },

    progress = {
        -- fire the |Progress| autocmd for progress shown by non-ui2 backends,
        -- so vim.ui.progress_status() works in statuslines regardless of view
        emit_event = true,
    },

    -- the stack backend's corners and looks, added to / overriding the
    -- built-in ones (stacks: top_right, bottom_right, top_left, bottom_left;
    -- styles: card, line). See lua/msgroute/stack.lua for the fields.
    stack = {
        stacks = {},
        styles = {},
        -- per-level icons for every style/view that doesn't set its own:
        -- { Error = "...", Warn = ..., Info = ..., Debug = ..., Trace = ... },
        -- each a string or fun(msg): string
        icons = {},
        -- :MsgRoute history / require("msgroute").history()
        history = { size = 200, date_format = "%R", width = 0.6, height = 0.6 },
    },

    -- messages kept for :MsgRoute log
    log = { size = 200 },

    -- msg_show kinds never routed (ui2 renders these specially)
    passthrough_kinds = {
        "search_cmd",
        "search_count",
        "empty",
        "wildlist",
        "confirm",
        "confirm_sub",
        "return_prompt",
    },
}

local M = {}

---@type msgroute.Config
M.options = vim.deepcopy(defaults)

---@param opts? msgroute.Config|table
function M.setup(opts)
    opts = opts or {}
    -- lists are replaced, not merged
    M.options = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts)
    if opts.routes then
        M.options.routes = opts.routes
    end
    for name, view in pairs(opts.views or {}) do
        M.options.views[name] = view -- a view given by the user replaces the default
    end
end

return M
