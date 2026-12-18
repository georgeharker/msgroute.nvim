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

vim.cmd(failed and "cq" or "qa!")
