-- Stacked floating toasts: msgroute's own notification windows.
--
-- A *stack* is a screen corner that toasts pile up from; a *style* says how
-- one toast looks. Both are plain tables (config `stack.stacks` /
-- `stack.styles`), and a style can hand rendering to a function. Every toast
-- is one floating window; a stack places its toasts nearest-corner-first and
-- hides those that don't fit until room frees up.

local api = vim.api
local config = require("msgroute.config")

local M = {}

local LEVEL = {
    [vim.log.levels.ERROR] = "Error",
    [vim.log.levels.WARN] = "Warn",
    [vim.log.levels.INFO] = "Info",
    [vim.log.levels.DEBUG] = "Debug",
    [vim.log.levels.TRACE] = "Trace",
}

---@class msgroute.stack.Stack
---@field anchor "NE"|"SE"|"NW"|"SW"
---@field margin? {top?: integer, right?: integer, bottom?: integer, left?: integer}
---@field gap? integer        rows between toasts
---@field avoid_msg? boolean  keep clear of ui2's msg window (bottom stacks)
---@field zindex? integer

---@class msgroute.stack.Hl
---@field body? string
---@field border? string
---@field title? string
---@field icon? string

---@class msgroute.stack.Ctx
---@field level string     "Error"|"Warn"|"Info"|"Debug"|"Trace"
---@field icon string
---@field title? string
---@field hl msgroute.stack.Hl  resolved highlight groups

---@class msgroute.stack.Style
---@field base? string        style to extend (by name)
---@field border? string|string[]  nil = 'winborder' (or "rounded")
---@field title? "border"|"inline"|false   where msg.title goes
---@field title_pos? "left"|"center"|"right"
---@field icon? "title"|"inline"|false     where the level icon goes
---@field icons? msgroute.stack.Icons     per-level icons for this style
---@field align? "left"|"right"
---@field padding? integer    columns either side of the text
---@field width? {min?: number, max?: number}  max < 1 = fraction of 'columns'
---@field max_height? integer
---@field winblend? integer
---@field hl? msgroute.stack.Hl|fun(msg: msgroute.Message, ctx: msgroute.stack.Ctx): msgroute.stack.Hl
---@field render? fun(msg: msgroute.Message, ctx: msgroute.stack.Ctx): {[1]: string, [2]: string?}[][]

---@type table<string, msgroute.stack.Stack>
M.stacks = {
    top_right = { anchor = "NE" },
    bottom_right = { anchor = "SE", avoid_msg = true },
    top_left = { anchor = "NW" },
    bottom_left = { anchor = "SW" },
}

---@type table<string, msgroute.stack.Style>
M.styles = {
    -- bordered box, icon + title on the border
    card = {
        title = "border",
        icon = "title",
        padding = 1,
        width = { min = 30, max = 0.4 },
        max_height = 10,
    },
    -- one borderless line, icon + title inline, right-aligned (like noice's mini)
    line = {
        border = "none",
        title = "inline",
        icon = "inline",
        align = "right",
        padding = 1,
        width = { min = 1, max = 0.5 },
        max_height = 5,
        winblend = 30,
        hl = { body = "MsgArea" },
    },
}

---@alias msgroute.stack.Icons table<"Error"|"Warn"|"Info"|"Debug"|"Trace", string|fun(msg: msgroute.Message): string>

---@type msgroute.stack.Icons
M.icons = {
    Error = "\u{f057} ",
    Warn = "\u{f071} ",
    Info = "\u{f05a} ",
    Debug = "\u{f188} ",
    Trace = "\u{f040} ",
}

local ns = api.nvim_create_namespace("msgroute.stack")

---@class msgroute.stack.Toast
---@field key any
---@field msg msgroute.Message
---@field opts table
---@field stack string
---@field buf? integer
---@field win? integer
---@field timer? uv.uv_timer_t
---@field rows integer  height including border
---@field cols integer  width including border

---@type table<string, msgroute.stack.Toast[]>
local stacks = {}
---@type table<any, msgroute.stack.Toast>
local by_key = {}

-- Highlights ----------------------------------------------------------------

local function set_hl()
    for _, lvl in pairs(LEVEL) do
        local diag = (lvl == "Debug" or lvl == "Trace") and "Comment" or ("Diagnostic" .. lvl)
        local links = {
            Body = "NormalFloat",
            Border = diag,
            Title = diag,
            Icon = diag,
        }
        for part, link in pairs(links) do
            api.nvim_set_hl(0, "MsgrouteStack" .. part .. lvl, { link = link, default = true })
        end
    end
    for name, link in pairs({ History = "NormalFloat", HistoryBorder = "FloatBorder" }) do
        api.nvim_set_hl(0, "Msgroute" .. name, { link = link, default = true })
    end
    api.nvim_set_hl(0, "MsgrouteHistoryDate", { link = "Special", default = true })
    api.nvim_set_hl(0, "MsgrouteHistoryTitle", { link = "Title", default = true })
end
set_hl()
api.nvim_create_autocmd("ColorScheme", {
    group = api.nvim_create_augroup("msgroute.stack.hl", { clear = true }),
    callback = set_hl,
})

-- Config lookups -------------------------------------------------------------

local function user()
    return config.options.stack or {}
end

---@param name string
---@return msgroute.stack.Stack
local function get_stack(name)
    return (user().stacks or {})[name] or M.stacks[name] or M.stacks.top_right
end

--- Resolve a style name or table (following `base`) to a flat table.
---@param style string|msgroute.stack.Style|nil
---@param depth? integer
---@return msgroute.stack.Style
local function get_style(style, depth)
    depth = depth or 0
    if style == nil then
        style = "card"
    end
    if type(style) == "string" then
        style = (user().styles or {})[style] or M.styles[style] or M.styles.card
    end
    if style.base and depth < 8 then
        return vim.tbl_extend("force", get_style(style.base, depth + 1), style, { base = false })
    end
    return style
end

-- Rendering ------------------------------------------------------------------

local function border_rows(border)
    if border == "none" or border == "" then
        return 0, 0
    elseif border == "shadow" then
        return 1, 1
    end
    return 2, 2
end

---@param max number
local function resolve_width(max)
    return max < 1 and math.floor(vim.o.columns * max) or max
end

--- Build the toast's lines, extmarks and window config.
---@param t msgroute.stack.Toast
---@return table cfg win config, string[] lines, table marks, msgroute.stack.Style style, msgroute.stack.Hl hl
local function layout_text(t)
    local msg, style = t.msg, get_style(t.opts.style)
    local level = LEVEL[msg.level] or "Info"
    local icon = t.opts.icon or msg.opts.icon or M.icon(msg, level, t.opts.icons, style.icons)
    if style.icon == false then
        icon = ""
    end
    local border = style.border or (vim.o.winborder ~= "" and vim.o.winborder or "rounded")
    local hl = {
        body = "MsgrouteStackBody" .. level,
        border = "MsgrouteStackBorder" .. level,
        title = "MsgrouteStackTitle" .. level,
        icon = "MsgrouteStackIcon" .. level,
    }
    ---@type msgroute.stack.Ctx
    local ctx = { level = level, icon = icon, title = msg.title, hl = hl }
    local over = type(style.hl) == "function" and style.hl(msg, ctx) or style.hl or {}
    ctx.hl = vim.tbl_extend("force", hl, over)
    hl = ctx.hl

    local on_border = border ~= "none" and border ~= ""
    local title_mode = style.title
    local icon_mode = style.icon
    if not on_border then
        title_mode = title_mode == "border" and "inline" or title_mode
        icon_mode = icon_mode == "title" and "inline" or icon_mode
    end
    local title = msg.title ~= "" and msg.title or nil

    ---@type {[1]: string, [2]: string?}[][]
    local rows
    if style.render then
        rows = style.render(msg, ctx)
    else
        rows = {}
        for i, line in ipairs(vim.split(msg.text, "\n", { plain = true })) do
            local row = {}
            if i == 1 and icon_mode == "inline" and icon ~= "" then
                row[#row + 1] = { icon, hl.icon }
            end
            if i == 1 and title_mode == "inline" and title then
                row[#row + 1] = { title .. ": ", hl.title }
            end
            row[#row + 1] = { line, hl.body }
            rows[#rows + 1] = row
        end
    end

    -- border title
    local btitle
    if on_border then
        -- " icon title ": the icon's own trailing space is dropped so the
        -- padding is one space either side whether or not there's a title
        local items = {}
        local border_icon = vim.trim(icon)
        if icon_mode == "title" and border_icon ~= "" then
            items[#items + 1] = { border_icon, hl.icon }
        end
        if title_mode == "border" and title then
            items[#items + 1] = { title, hl.title }
        end
        if #items > 0 then
            btitle = { { " ", hl.border } }
            for i, item in ipairs(items) do
                btitle[#btitle + 1] = item
                btitle[#btitle + 1] = { " ", i < #items and hl.title or hl.border }
            end
        end
    end

    -- width
    local pad = style.padding or 0
    local text_w = 0
    for _, row in ipairs(rows) do
        local w = 0
        for _, c in ipairs(row) do
            w = w + vim.fn.strdisplaywidth(c[1])
        end
        row.w = w
        text_w = math.max(text_w, w)
    end
    local title_w = 0
    for _, c in ipairs(btitle or {}) do
        title_w = title_w + vim.fn.strdisplaywidth(c[1])
    end
    local _, bcols = border_rows(border)
    local wcfg = style.width or {}
    local max_w = math.min(resolve_width(wcfg.max or 0.4), vim.o.columns - bcols - 2)
    local width = math.max(text_w + pad * 2, title_w + 2, wcfg.min or 1)
    width = math.max(1, math.min(width, max_w))

    -- lines + extmarks
    local lines, marks = {}, {}
    for r, row in ipairs(rows) do
        local lead = pad
        if style.align == "right" and row.w + pad * 2 < width then
            lead = width - row.w - pad
        end
        local text, col = (" "):rep(lead), lead
        for _, c in ipairs(row) do
            text = text .. c[1]
            if c[2] then
                marks[#marks + 1] = { r - 1, col, col + #c[1], c[2] }
            end
            col = col + #c[1]
        end
        lines[#lines + 1] = text
    end

    local cfg = {
        relative = "editor",
        width = width,
        border = border,
        title = btitle,
        title_pos = btitle and (style.title_pos or "left") or nil,
        focusable = false,
        style = "minimal",
        zindex = get_stack(t.stack).zindex or 150,
    }
    return cfg, lines, marks, style, hl
end

---@param t msgroute.stack.Toast
local function render(t)
    local cfg, lines, marks, style, hl = layout_text(t)
    if not (t.buf and api.nvim_buf_is_valid(t.buf)) then
        t.buf = api.nvim_create_buf(false, true)
        vim.bo[t.buf].bufhidden = "wipe"
    end
    api.nvim_buf_set_lines(t.buf, 0, -1, false, lines)
    api.nvim_buf_clear_namespace(t.buf, ns, 0, -1)
    for _, m in ipairs(marks) do
        api.nvim_buf_set_extmark(t.buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
    end
    if t.win and api.nvim_win_is_valid(t.win) then
        cfg.relative = nil -- position is layout()'s; it needs row/col alongside
        api.nvim_win_set_config(t.win, cfg)
    else
        cfg.row, cfg.col, cfg.height, cfg.hide, cfg.noautocmd = 0, 0, 1, true, true
        t.win = api.nvim_open_win(t.buf, false, cfg)
    end
    vim.wo[t.win].winhighlight = table.concat({
        "Normal:" .. hl.body,
        "NormalFloat:" .. hl.body,
        "FloatBorder:" .. hl.border,
        "FloatTitle:" .. hl.title,
    }, ",")
    vim.wo[t.win].wrap = true
    -- wrapped lines keep the line's leading padding
    vim.wo[t.win].breakindent = true
    vim.wo[t.win].breakindentopt = ""
    vim.wo[t.win].winblend = style.winblend or 0
    local h = api.nvim_win_text_height(t.win, {}).all
    h = math.max(1, math.min(h, style.max_height or 10))
    api.nvim_win_set_config(t.win, { height = h })
    local brows, bcols = border_rows(cfg.border)
    t.rows, t.cols = h + brows, cfg.width + bcols
end

-- Layout ---------------------------------------------------------------------

--- Rows above ui2's msg window, if it's showing.
local function msg_win_rows()
    local ok, ui = pcall(require, "vim._core.ui2")
    local win = ok and ui.wins and ui.wins.msg
    if not (win and api.nvim_win_is_valid(win)) or api.nvim_win_get_config(win).hide then
        return 0
    end
    local c = api.nvim_win_get_config(win)
    return api.nvim_win_get_height(win) + select(1, border_rows(c.border or "none"))
end

---@param name string
local function layout(name)
    local list = stacks[name] or {}
    local st = get_stack(name)
    local m = st.margin or {}
    local tabline = vim.o.showtabline == 2 or (vim.o.showtabline == 1 and #api.nvim_list_tabpages() > 1)
    local top = (m.top or 0) + (tabline and 1 or 0)
    local bottom = vim.o.lines - vim.o.cmdheight - (vim.o.laststatus > 0 and 1 or 0) - (m.bottom or 0)
    if st.avoid_msg then
        bottom = bottom - msg_win_rows()
    end
    local south = st.anchor:sub(1, 1) == "S"
    local east = st.anchor:sub(2, 2) == "E"
    local gap = st.gap or 0
    local cursor = south and bottom or top
    for _, t in ipairs(list) do
        if t.win and api.nvim_win_is_valid(t.win) then
            local row = south and (cursor - t.rows) or cursor
            local fits = row >= top and row + t.rows <= bottom
            local col = east and (vim.o.columns - (m.right or 1) - t.cols) or (m.left or 1)
            if fits then
                api.nvim_win_set_config(t.win, { relative = "editor", row = row, col = math.max(0, col), hide = false })
                cursor = south and (row - gap) or (row + t.rows + gap)
            else
                api.nvim_win_set_config(t.win, { hide = true })
            end
        end
    end
end

local function layout_all()
    for name in pairs(stacks) do
        layout(name)
    end
end

-- Follow ui2's msg window: it's shown/resized by set_pos() and hidden by
-- msg:clear() (both internal), so re-place avoid_msg stacks after either.
local followed = false
local function follow_msg_win()
    if followed then
        return
    end
    local ok, msgs = pcall(require, "vim._core.ui2.messages")
    if not (ok and type(msgs.set_pos) == "function" and msgs.msg and type(msgs.msg.clear) == "function") then
        return
    end
    followed = true
    local function relayout()
        for name, list in pairs(stacks) do
            if #list > 0 and get_stack(name).avoid_msg then
                layout(name)
            end
        end
    end
    local set_pos, clear = msgs.set_pos, msgs.msg.clear
    msgs.set_pos = function(tgt, ...)
        local r = set_pos(tgt, ...)
        if tgt == nil or tgt == "msg" then
            vim.schedule(relayout)
        end
        return r
    end
    msgs.msg.clear = function(...)
        local r = clear(...)
        vim.schedule(relayout)
        return r
    end
end

-- Lifecycle ------------------------------------------------------------------

---@param t msgroute.stack.Toast
local function close(t)
    if t.timer then
        t.timer:stop()
        t.timer:close()
        t.timer = nil
    end
    if t.win and api.nvim_win_is_valid(t.win) then
        api.nvim_win_close(t.win, true)
    end
    t.win, t.buf = nil, nil
    if t.key ~= nil and by_key[t.key] == t then
        by_key[t.key] = nil
    end
    local list = stacks[t.stack] or {}
    for i, x in ipairs(list) do
        if x == t then
            table.remove(list, i)
            break
        end
    end
    layout(t.stack)
end

---@param t msgroute.stack.Toast
local function arm(t)
    if t.timer then
        t.timer:stop()
    end
    local timeout = t.opts.timeout
    if timeout == false or timeout == 0 then
        return
    end
    t.timer = t.timer or vim.uv.new_timer()
    t.timer:start(
        timeout or 3000,
        0,
        vim.schedule_wrap(function()
            if not t.timer then
                return
            end
            local keep = t.opts.keep
            if keep and keep(t.msg) then
                return arm(t)
            end
            close(t)
        end)
    )
end

--- Level icon: the first set of view `icons`, style `icons`, config
--- `stack.icons`, then the built-in ones. An entry is a string or fun(msg).
---@param msg msgroute.Message
---@param level string
---@param ... msgroute.stack.Icons?
---@return string
function M.icon(msg, level, ...)
    local n = select("#", ...)
    local sets = { ... } -- may have nil gaps: walk by count
    sets[n + 1], sets[n + 2] = user().icons, M.icons
    for i = 1, n + 2 do
        local v = sets[i] and sets[i][level]
        if type(v) == "function" then
            v = v(msg)
        end
        if v ~= nil then
            return v
        end
    end
    return ""
end

-- History --------------------------------------------------------------------

---@class msgroute.stack.Entry
---@field time integer
---@field level string
---@field icon string
---@field title? string
---@field text string

---@type msgroute.stack.Entry[]
local history = {}
---@type table<any, msgroute.stack.Entry>
local history_by_key = {}

---@param msg msgroute.Message
---@param opts table
local function record(msg, opts)
    local level = LEVEL[msg.level] or "Info"
    local key = msg.id
    local e = key ~= nil and history_by_key[key] or nil
    if not e then
        e = {}
        history[#history + 1] = e
        if key ~= nil then
            history_by_key[key] = e
        end
        local size = (user().history or {}).size or 200
        while #history > size do
            local old = table.remove(history, 1)
            for k, v in pairs(history_by_key) do
                if v == old then
                    history_by_key[k] = nil
                end
            end
        end
    end
    e.time, e.level, e.title, e.text = os.time(), level, msg.title, msg.text
    e.icon = opts.icon or msg.opts.icon or M.icon(msg, level, opts.icons, get_style(opts.style).icons)
end

---@return msgroute.stack.Entry[] oldest first
function M.get_history()
    return vim.deepcopy(history)
end

function M.clear_history()
    history, history_by_key = {}, {}
end

local HISTORY_FT = "msgroute_history"

--- Toggle a window listing past toasts, newest first.
function M.show_history()
    if vim.bo.filetype == HISTORY_FT then
        return vim.cmd.close()
    end
    local cfg = user().history or {}
    local date_format = cfg.date_format or "%R"
    -- the prefix is overlaid on leading spaces (as snacks does) so that
    -- 'breakindent' lines wrapped text up under the message
    local lines, prefixes = {}, {}
    for i = #history, 1, -1 do
        local e = history[i]
        local parts = {
            { os.date(date_format, e.time), "MsgrouteHistoryDate" },
            { e.icon ~= "" and vim.trim(e.icon) or nil, "MsgrouteStackIcon" .. e.level },
            { e.level:upper(), "MsgrouteStackTitle" .. e.level },
            { e.title ~= "" and e.title or nil, "MsgrouteHistoryTitle" },
        }
        local virt, width = {}, 0
        for _, p in ipairs(parts) do
            if p[1] then
                virt[#virt + 1] = { p[1], p[2] }
                virt[#virt + 1] = { " " }
                width = width + vim.fn.strdisplaywidth(p[1]) + 1
            end
        end
        prefixes[#lines] = virt
        local indent = (" "):rep(width)
        for _, l in ipairs(vim.split(e.text, "\n", { plain = true })) do
            lines[#lines + 1] = indent .. l
        end
    end
    if #lines == 0 then
        lines = { "No notifications" }
    end
    local buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    for row, virt in pairs(prefixes) do
        api.nvim_buf_set_extmark(buf, ns, row, 0, { virt_text = virt, virt_text_pos = "overlay" })
    end
    vim.bo[buf].modifiable = false
    vim.bo[buf].bufhidden = "wipe"
    local w = math.floor(vim.o.columns * (cfg.width or 0.6))
    local h = math.floor(vim.o.lines * (cfg.height or 0.6))
    local win = api.nvim_open_win(buf, true, {
        relative = "editor",
        width = w,
        height = h,
        row = math.floor((vim.o.lines - h) / 2) - 1,
        col = math.floor((vim.o.columns - w) / 2),
        border = cfg.border or (vim.o.winborder ~= "" and vim.o.winborder or "rounded"),
        title = " Notification History ",
        title_pos = "center",
        zindex = 100,
    })
    vim.wo[win].winhighlight = "Normal:MsgrouteHistory,FloatBorder:MsgrouteHistoryBorder"
    vim.wo[win].wrap = true
    vim.wo[win].breakindent = true
    vim.wo[win].cursorline = true
    vim.wo[win].fillchars = "eob: "
    vim.bo[buf].filetype = HISTORY_FT
    for _, key in ipairs({ "q", "<Esc>" }) do
        vim.keymap.set("n", key, "<cmd>close<cr>", { buffer = buf, nowait = true, desc = "Close" })
    end
end

--- Show (or update, by msg.id) a toast.
---@param msg msgroute.Message
---@param opts table  stack, style, timeout (ms|false), keep(msg), icon
function M.show(msg, opts)
    local key = msg.id
    local t = key ~= nil and by_key[key] or nil
    local stack = opts.stack or "top_right"
    if t and t.stack ~= stack then
        close(t)
        t = nil
    end
    if not t then
        t = { key = key, stack = stack, rows = 0, cols = 0 }
        stacks[stack] = stacks[stack] or {}
        table.insert(stacks[stack], t)
        if key ~= nil then
            by_key[key] = t
        end
    end
    t.msg, t.opts = msg, opts
    if opts.history ~= false and msg.history ~= false then
        record(msg, opts)
    end
    if get_stack(stack).avoid_msg then
        follow_msg_win()
    end
    render(t)
    layout(stack)
    arm(t)
end

--- Close toasts: all of them, or one stack's.
---@param stack? string
function M.dismiss(stack)
    for name, list in pairs(stacks) do
        if stack == nil or name == stack then
            for i = #list, 1, -1 do
                close(list[i])
            end
        end
    end
end

local group = api.nvim_create_augroup("msgroute.stack", { clear = true })
api.nvim_create_autocmd("VimResized", { group = group, callback = layout_all })
-- floats live in one tabpage: reopen toasts in the new one
api.nvim_create_autocmd("TabEnter", {
    group = group,
    callback = function()
        local tab = api.nvim_get_current_tabpage()
        for _, list in pairs(stacks) do
            for _, t in ipairs(list) do
                if t.win and api.nvim_win_is_valid(t.win) and api.nvim_win_get_tabpage(t.win) ~= tab then
                    api.nvim_win_close(t.win, true)
                    t.win, t.buf = nil, nil
                    render(t)
                end
            end
        end
        layout_all()
    end,
})

return M
