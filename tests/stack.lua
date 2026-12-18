-- nvim --clean --headless -l tests/stack.lua
vim.opt.rtp:prepend(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
vim.o.lines, vim.o.columns, vim.o.cmdheight, vim.o.laststatus = 30, 100, 1, 2

local failed = false
local function ok(c, what)
    failed = failed or not c
    print((c and "PASS " or "FAIL ") .. what)
end

local mr = require("msgroute")
mr.setup({
    stack = {
        styles = {
            custom = {
                base = "card",
                hl = function()
                    return { border = "Comment" }
                end,
                render = function(msg)
                    return { { { "<" .. msg.text .. ">", "Title" } } }
                end,
            },
        },
    },
    views = {
        top = { backend = "stack", stack = "top_right", style = "card", timeout = 100 },
        bot = { backend = "stack", stack = "bottom_right", style = "line", timeout = false },
        cus = { backend = "stack", stack = "top_left", style = "custom", timeout = false },
    },
})

local function floats()
    local out = {}
    for _, w in ipairs(vim.api.nvim_list_wins()) do
        local c = vim.api.nvim_win_get_config(w)
        if c.relative ~= "" and not c.hide then
            local b = vim.api.nvim_win_get_buf(w)
            out[#out + 1] = {
                win = w,
                row = c.row,
                col = c.col,
                text = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "|"),
                whl = vim.wo[w].winhighlight,
                title = c.title,
            }
        end
    end
    table.sort(out, function(a, b)
        return a.row < b.row
    end)
    return out
end

mr.show("top", { text = "one", title = "t1", level = vim.log.levels.WARN })
mr.show("top", { text = "two", title = "t2" })
local f = floats()
ok(#f == 2 and f[1].text:find("one") and f[2].text:find("two"), "top stack: two toasts, oldest at the top")
ok(f[1].row == 0 and f[2].row == 3, "top stack: placed edge to edge (1 line + border)")
ok(f[1].whl:find("MsgrouteStackBorderWarn", 1, true) ~= nil, "level picks the highlight group")
ok(f[1].title and f[1].title[2] and f[1].title[2][1]:find("\u{f071}", 1, true), "card: level icon on the border")

mr.show("bot", { text = "p 10%", id = "job" })
mr.show("bot", { text = "p 50%", id = "job" })
local bots = vim.tbl_filter(function(x)
    return x.text:find("p ")
end, floats())
ok(#bots == 1 and bots[1].text:find("50%%"), "same id updates in place")
ok(bots[1].row + 1 == vim.o.lines - 1 - 1, "bottom stack sits above the statusline and cmdline")
ok(bots[1].text:match("^%s+") ~= nil, "line style: right-aligned")

mr.show("cus", { text = "x" })
local cus = vim.tbl_filter(function(x)
    return x.text:find("<x>", 1, true)
end, floats())[1]
ok(cus and cus.col == 1 and cus.whl:find("FloatBorder:Comment", 1, true), "custom style: render + hl callback")

-- overflow: a tall stack hides what doesn't fit, then shows it as room frees
for i = 1, 12 do
    mr.show("cus", { text = "n" .. i, id = "n" .. i })
end
local shown = #vim.tbl_filter(function(x)
    return x.text:find("<n", 1, true)
end, floats())
ok(shown < 12 and shown > 0, ("overflow hides toasts that don't fit (%d shown)"):format(shown))
mr.dismiss("top_left")
ok(#vim.tbl_filter(function(x)
    return x.col == 1
end, floats()) == 0, "dismiss(stack) closes that stack only")

vim.wait(400, function()
    return #vim.tbl_filter(function(x)
        return x.text:find("one") or x.text:find("two")
    end, floats()) == 0
end)
ok(#vim.tbl_filter(function(x)
    return x.text:find("two")
end, floats()) == 0, "timeout closes toasts")
ok(#floats() == 1, "timeout false keeps the progress toast")
mr.dismiss()
ok(#floats() == 0, "dismiss() closes everything")

-- icons: view > style > config > built-in; strings or functions
local S = require("msgroute.stack")
local m = mr.Message.new({ text = "x", level = vim.log.levels.WARN })
require("msgroute.config").options.stack.icons = {
    Warn = "C",
    Info = function(msg)
        return "F" .. msg.text
    end,
}
ok(S.icon(m, "Warn", { Warn = "V" }, { Warn = "S" }) == "V", "view icons win")
ok(S.icon(m, "Warn", nil, { Warn = "S" }) == "S", "then style icons (nil view set skipped)")
ok(S.icon(m, "Warn", nil, nil) == "C", "then config stack.icons")
ok(S.icon(m, "Info") == "Fx", "icon functions get the message")
ok(S.icon(m, "Error") == S.icons.Error, "then the built-in icon")

-- history: newest last, updates by id, running progress left out
S.clear_history()
mr.show("top", { text = "first", title = "a" })
mr.show("bot", { text = "10%", id = "p" })
mr.show("bot", { text = "done", id = "p" })
local B = require("msgroute.router").view("bot")
B:progress(mr.Message.new({ event = "progress", text = "run", id = "lsp1", progress = { done = false } }))
local h = S.get_history()
ok(#h == 2 and h[1].text == "first" and h[2].text == "done", "history keeps one entry per id, oldest first")
B:progress(mr.Message.new({ event = "progress", text = "ok", id = "lsp1", progress = { done = true } }))
ok(#S.get_history() == 3, "finished progress is recorded")
mr.history()
local hb = vim.api.nvim_get_current_buf()
local hl1 = vim.api.nvim_buf_get_lines(hb, 0, 1, false)[1]
-- the time/icon/level/title prefix is an overlay on the line's leading spaces
local mark = vim.api.nvim_buf_get_extmarks(hb, -1, { 0, 0 }, { 0, -1 }, { details = true })[1]
local prefix = mark and table.concat(vim.tbl_map(function(c)
    return c[1]
end, mark[4].virt_text)) or ""
ok(
    vim.bo[hb].filetype == "msgroute_history" and prefix:find("INFO", 1, true) and hl1:find("ok", 1, true),
    "history window lists newest first"
)
mr.history()
ok(vim.bo.filetype ~= "msgroute_history", "history() again closes it")
mr.dismiss()

vim.cmd(failed and "cq" or "qa!")
