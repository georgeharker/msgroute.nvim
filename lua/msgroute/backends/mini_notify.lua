-- nvim-mini/mini.notify (requires require("mini.notify").setup()).
-- View opts: timeout (ms, default 5000; false keeps until removed).

local Backend = require("msgroute.backend").Backend
local Message = require("msgroute.message")

---@class msgroute.backends.MiniNotify: msgroute.Backend
---@field ids table<integer|string, integer>
local MiniNotify = Backend:extend("mini_notify")

function MiniNotify:init()
    self.ids = {}
end

function MiniNotify:available()
    return _G.MiniNotify ~= nil
end

---@param msg msgroute.Message
---@return string
local function text(msg)
    if msg.title and msg.title ~= "" then
        return msg.title .. ": " .. msg.text
    end
    return msg.text
end

---@param id integer
---@param timeout integer|false
local function remove_after(id, timeout)
    if timeout then
        vim.defer_fn(function()
            pcall(_G.MiniNotify.remove, id)
        end, timeout)
    end
end

---@param msg msgroute.Message
function MiniNotify:notify(msg)
    local key = msg.id
    local id = key ~= nil and self.ids[key]
    if id and pcall(_G.MiniNotify.update, id, { msg = text(msg), level = Message.level_name(msg.level) }) then
        -- updated in place
    else
        id = _G.MiniNotify.add(text(msg), Message.level_name(msg.level))
    end
    if key ~= nil then
        self.ids[key] = id
    end
    remove_after(id, self:timeout(msg, 5000))
end

---@param msg msgroute.Message
function MiniNotify:progress(msg)
    local done = msg.progress and msg.progress.done
    local id = self.ids[msg.id]
    if not (id and pcall(_G.MiniNotify.update, id, { msg = text(msg) })) then
        id = _G.MiniNotify.add(text(msg), "INFO")
    end
    if done then
        self.ids[msg.id] = nil
        remove_after(id, self:timeout(msg, 2000))
    else
        self.ids[msg.id] = id
    end
end

return MiniNotify
