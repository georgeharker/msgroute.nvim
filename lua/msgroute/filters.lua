-- Filters are plain functions: fun(msg: msgroute.Message): boolean
-- This module only provides builders and combinators for common cases;
-- any function works as a route filter.

local levels = vim.log.levels

---@alias msgroute.Filter fun(msg: msgroute.Message): boolean?

local F = {}

---@param ... string
---@return table<string, true>
local function set(...)
    local s = {}
    for _, v in ipairs({ ... }) do
        s[v] = true
    end
    return s
end

--- msg.event is one of the given events ("notify", "msg_show", "progress").
---@param ... msgroute.Event
---@return msgroute.Filter
function F.event(...)
    local s = set(...)
    return function(m)
        return s[m.event] == true
    end
end

--- msg.kind is one of the given |ui-messages| kinds (e.g. "emsg", "wmsg", "echo").
---@param ... string
---@return msgroute.Filter
function F.kind(...)
    local s = set(...)
    return function(m)
        return s[m.kind] == true
    end
end

--- msg.text matches a Lua pattern (or plain substring with plain=true).
---@param pattern string
---@param plain? boolean
---@return msgroute.Filter
function F.find(pattern, plain)
    return function(m)
        return m.text:find(pattern, 1, plain) ~= nil
    end
end

--- msg.title (vim.notify opts.title / LSP client name) matches a Lua pattern.
---@param pattern string
---@param plain? boolean
---@return msgroute.Filter
function F.title(pattern, plain)
    return function(m)
        return m.title ~= nil and m.title:find(pattern, 1, plain) ~= nil
    end
end

--- Progress source (e.g. LSP client name) matches a Lua pattern.
---@param pattern string
---@return msgroute.Filter
function F.source(pattern)
    return function(m)
        local src = m.progress and m.progress.source
        return src ~= nil and src:find(pattern) ~= nil
    end
end

--- msg.level >= level.
---@param level integer
---@return msgroute.Filter
function F.min_level(level)
    return function(m)
        return m.level >= level
    end
end

--- msg.level <= level.
---@param level integer
---@return msgroute.Filter
function F.max_level(level)
    return function(m)
        return m.level <= level
    end
end

--- Message text has more than n lines.
---@param n integer
---@return msgroute.Filter
function F.lines_over(n)
    return function(m)
        local _, count = m.text:gsub("\n", "")
        return count + 1 > n
    end
end

---@param ... msgroute.Filter
---@return msgroute.Filter
function F.all(...)
    local fs = { ... }
    return function(m)
        for _, f in ipairs(fs) do
            if not f(m) then
                return false
            end
        end
        return true
    end
end

---@param ... msgroute.Filter
---@return msgroute.Filter
function F.any(...)
    local fs = { ... }
    return function(m)
        for _, f in ipairs(fs) do
            if f(m) then
                return true
            end
        end
        return false
    end
end

---@param f msgroute.Filter
---@return msgroute.Filter
function F.negate(f)
    return function(m)
        return not f(m)
    end
end

-- Ready-made filters --------------------------------------------------------

F.errors = F.min_level(levels.ERROR)
F.warnings = F.min_level(levels.WARN)
F.notify = F.event("notify")
F.msg_show = F.event("msg_show")
F.progress = F.event("progress")
--- Neovim's own error messages (not vim.notify).
F.nvim_errors = F.all(F.msg_show, F.errors)
--- "E486: Pattern not found" and friends from search.
F.search_not_found = F.all(F.kind("emsg"), F.find("E486:", true))
--- Write confirmations: `"foo.lua" 42L, 1234B written`.
F.written = F.all(F.msg_show, F.find("%d+L, %d+B"))
--- Undo/redo summaries: "1 change; before #3  2 seconds ago".
F.undo = F.all(
    F.msg_show,
    F.any(F.kind("undo"), F.find("^%d+ changes?; "), F.find("^%d+ fewer lines"), F.find("^%d+ more lines?"))
)

return F
