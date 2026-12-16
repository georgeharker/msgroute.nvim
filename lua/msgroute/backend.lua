-- Backend base class and registry.
--
-- A backend displays messages. Subclass with Backend:extend(name) and
-- override the hooks below; register it with msgroute.register_backend()
-- (or put it at lua/msgroute/backends/<name>.lua).
--
-- A *view* (configured in opts.views) is a named backend instance with
-- options; routes send messages to views.

---@class msgroute.Backend
---@field name string
---@field opts table   view options (minus `backend`)
---@field sync boolean must run inside ui2's msg_show callback (only ui2 does)
local Backend = {}
Backend.__index = Backend
Backend.name = "base"
Backend.sync = false

---@param name string
---@return msgroute.Backend class
function Backend:extend(name)
    local cls = setmetatable({ name = name }, { __index = self })
    cls.__index = cls
    return cls
end

---@param opts? table
---@return msgroute.Backend
function Backend:new(opts)
    local o = setmetatable({ opts = opts or {} }, self)
    o:init()
    return o
end

--- Called once on construction.
function Backend:init() end

--- Whether the backend can be used right now (dependency loaded/enabled).
--- Views with a list of backends use the first available one.
---@return boolean
function Backend:available()
    return true
end

--- Show a one-off message (notify / msg_show).
---@param msg msgroute.Message
function Backend:notify(msg) ---@diagnostic disable-line: unused-local
    error(("msgroute: backend %s does not implement notify()"):format(self.name))
end

--- Show or update a progress message. msg.id is stable across updates and
--- msg.progress.done marks the final one. Default: only show completion.
---@param msg msgroute.Message
function Backend:progress(msg)
    if msg.progress and msg.progress.done then
        self:notify(msg)
    end
end

---@param msg msgroute.Message
function Backend:show(msg)
    if msg.event == "progress" then
        return self:progress(msg)
    end
    return self:notify(msg)
end

--- Timeout from route/view options, in ms.
---@param msg msgroute.Message
---@param default integer
---@return integer|false
function Backend:timeout(msg, default)
    local t = msg.opts.timeout
    if t == nil then
        t = self.opts.timeout
    end
    if t == nil then
        return default
    end
    return t
end

-- Registry -----------------------------------------------------------------

local registry = {} ---@type table<string, msgroute.Backend>

local M = { Backend = Backend }

---@param name string
---@param cls msgroute.Backend
function M.register(name, cls)
    registry[name] = cls
end

---@param name string
---@return msgroute.Backend? class
function M.get(name)
    if registry[name] then
        return registry[name]
    end
    local ok, cls = pcall(require, "msgroute.backends." .. name)
    if ok then
        registry[name] = cls
        return cls
    end
end

return M
