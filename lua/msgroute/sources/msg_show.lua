-- Hook ui2's msg_show handler (vim._core.ui2.messages.msg_show).
--
-- ui2 dispatches UI events by looking up the handler on its messages module
-- at call time, so replacing the field intercepts every message. This relies
-- on ui2 internals (as does tiny-cmdline.nvim) and may need updating as ui2
-- evolves.

local Message = require("msgroute.message")
local config = require("msgroute.config")
local router = require("msgroute.router")

local M = {}

---@type fun(...)?
local orig
---@type table? ui2's messages module
local msgs

--- Messages echoed by the ui2 backend, by id: target to force, or false to drop.
---@type table<integer|string, {target: string|false, keep: boolean}>
local expected = {}

---@return table? ui2 module when enabled
local function ui2()
    local ok, ui = pcall(require, "vim._core.ui2")
    if ok and ui.msg and ui.msg.msg_show then
        return ui
    end
end

---@return boolean
function M.active()
    return orig ~= nil and msgs ~= nil and msgs.msg_show ~= orig
end

--- Expect a message we are about to nvim_echo, and route it to target.
---@param id integer|string
---@param target string|false  ui2 target ("msg"|"pager"|"cmd"), or false to drop
---@param keep? boolean        keep the expectation for later updates (progress)
function M.expect(id, target, keep)
    expected[id] = { target = target, keep = keep or false }
end

---@param id integer|string
function M.forget(id)
    expected[id] = nil
end

--- Call ui2's original msg_show, optionally forcing the target window.
---@param args table table.pack()ed msg_show args
---@param target? string
function M.passthrough(args, target)
    if not orig then
        return
    end
    local ui = ui2()
    if not (target and ui) then
        return orig(unpack(args, 1, args.n))
    end
    -- ui2 picks the target from cfg.msg.targets[trigger] / [kind] before
    -- falling back to cfg.msg.target; force it by swapping the table.
    local saved = ui.cfg.msg.targets
    ui.cfg.msg.targets = setmetatable({}, {
        __index = function()
            return target
        end,
    })
    local ok, err = pcall(orig, unpack(args, 1, args.n))
    ui.cfg.msg.targets = saved
    if not ok then
        error(err, 0)
    end
end

local function pack(...)
    return { n = select("#", ...), ... }
end

local function handler(...)
    local args = pack(...)
    local kind, id = args[1], args[6]

    local exp = id ~= nil and expected[id]
    if exp then
        if not exp.keep then
            expected[id] = nil
        end
        if exp.target == false then
            return
        end
        return M.passthrough(args, exp.target)
    end

    if vim.tbl_contains(config.options.passthrough_kinds, kind) then
        require("msgroute.log").add(Message.from_msg_show(args), "passthrough_kinds", { "ui2" })
        return orig(...)
    end

    local msg = Message.from_msg_show(args)
    if msg.event == "progress" then
        -- someone else's nvim_echo(kind="progress"): Nvim already fired |Progress|
        msg.progress = { status = "running", done = false, emitted = true }
    end
    if not router.dispatch(msg) then
        return orig(...)
    end
end

--- Install the hook. Safe to call repeatedly (e.g. before and after ui2 is enabled).
---@return boolean attached
function M.attach()
    local ui = ui2()
    if not ui then
        return false
    end
    if msgs == ui.msg and ui.msg.msg_show == handler then
        return true
    end
    msgs = ui.msg
    orig = msgs.msg_show
    msgs.msg_show = handler
    return true
end

function M.detach()
    if msgs and orig and msgs.msg_show == handler then
        msgs.msg_show = orig
    end
    orig, msgs = nil, nil
end

return M
