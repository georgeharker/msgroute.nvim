-- Normalised message passed through filters and to backends.

local levels = vim.log.levels

---@alias msgroute.Event "notify"|"msg_show"|"progress"

---@class msgroute.Progress
---@field status "running"|"success"|"failed"|"cancel"
---@field percent? integer
---@field source? string   e.g. the LSP client name
---@field title? string    task title, e.g. "Indexing"
---@field message? string  current detail, e.g. the file being indexed
---@field done boolean
---@field emitted? boolean a |Progress| event was already fired for this update

---@class msgroute.Message
---@field event msgroute.Event
---@field kind string      |ui-messages| kind for msg_show; "notify" / "lsp" otherwise
---@field text string      plain text (chunks concatenated)
---@field level integer    vim.log.levels.*
---@field title? string
---@field id? integer|string  stable id: updates with the same id replace in place
---@field opts table       vim.notify opts (passed through to notifier backends)
---@field history boolean
---@field progress? msgroute.Progress
---@field raw? table       msg_show args (table.pack), set for ui2-originated messages
---@field chunks? table    msg_show content ({attr, text, hl_id}[])
local Message = {}
Message.__index = Message

---@param fields table
---@return msgroute.Message
function Message.new(fields)
    local m = setmetatable(fields, Message)
    m.text = m.text or ""
    m.level = m.level or levels.INFO
    m.opts = m.opts or {}
    if m.history == nil then
        m.history = true
    end
    return m
end

local kind_level = {
    emsg = levels.ERROR,
    echoerr = levels.ERROR,
    lua_error = levels.ERROR,
    rpc_error = levels.ERROR,
    wmsg = levels.WARN,
}

--- Build from ui2's msg_show(kind, content, replace_last, history, append, id, trigger).
---@param args table table.pack()ed msg_show arguments
---@return msgroute.Message
function Message.from_msg_show(args)
    local kind, content = args[1], args[2]
    local parts = {}
    for _, c in ipairs(content or {}) do
        parts[#parts + 1] = c[2]
    end
    return Message.new({
        event = kind == "progress" and "progress" or "msg_show",
        kind = kind,
        text = table.concat(parts),
        chunks = content,
        level = kind_level[kind] or levels.INFO,
        id = args[6],
        history = args[4],
        raw = args,
    })
end

---@param level integer
---@return string "ERROR"|"WARN"|...
function Message.level_name(level)
    for name, v in pairs(levels) do
        if v == level then
            return name
        end
    end
    return "INFO"
end

---@return msgroute.Message a shallow copy (routes may adjust opts per view)
function Message:copy()
    local c = setmetatable({}, Message)
    for k, v in pairs(self) do
        c[k] = v
    end
    c.opts = vim.deepcopy(self.opts)
    return c
end

return Message
