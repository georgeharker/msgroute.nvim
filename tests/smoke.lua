vim.opt.rtp:prepend(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
local seen_orig, spy = {}, {}
-- fake ui2
package.loaded["vim._core.ui2"] = { cfg = { msg = { targets = {} } }, msg = {
  msg_show = function(kind, content, _, _, _, id)
    table.insert(seen_orig, { kind = kind, id = id, target = package.loaded["vim._core.ui2"].cfg.msg.targets[kind] })
  end } }
local orig_notify_calls = 0
vim.notify = function() orig_notify_calls = orig_notify_calls + 1 end

local mr = require("msgroute")
local F = mr.filters
local Spy = mr.Backend:extend("spy")
function Spy:notify(m) table.insert(spy, { view = self.opts.tag, ev = m.event, text = m.text, timeout = m.opts.timeout }) end
function Spy:progress(m) table.insert(spy, { view = self.opts.tag, ev = "progress", done = m.progress.done, text = m.text }) end
mr.register_backend("spy", Spy)

mr.setup({
  views = { toast = { backend = { "nope", "spy" }, tag = "toast" } },
  routes = {
    { filter = F.all(F.notify, F.title("whichpy")), view = "mini" },
    { filter = F.search_not_found, view = "mini" },
    { filter = function(m) return m.text:find("Unknown font") end, view = "skip" },
    { filter = F.nvim_errors, view = "toast", opts = { timeout = 123 } },
  },
})
local failed = false
local function ok(c, what) failed = failed or not c; print((c and "PASS " or "FAIL ") .. what) end
local ui = package.loaded["vim._core.ui2"]

vim.notify("hello", vim.log.levels.WARN, { title = "x" })
ok(spy[1] and spy[1].view == "toast" and spy[1].text == "hello", "notify default -> toast (chain skipped unknown backend)")

-- whichpy -> mini (ui2 backend): should nvim_echo with expectation; fake ui doesn't receive echo,
-- so check expectation by calling the hooked msg_show with the id
vim.notify("venv set", vim.log.levels.INFO, { title = "whichpy" })
ok(#spy == 1, "whichpy not sent to toast")
ui.msg.msg_show("", { { 0, "venv", 0 } }, false, true, false, "msgroute.ui2.1", "")
ok(seen_orig[1] and seen_orig[1].id == "msgroute.ui2.1" and seen_orig[1].target == "msg", "echoed whichpy steered to ui2 msg target")
ok(next(ui.cfg.msg.targets) == nil and getmetatable(ui.cfg.msg.targets) == nil, "targets restored")

ui.msg.msg_show("emsg", { { 0, "E486: Pattern not found: foo", 0 } }, false, true, false, 7, "")
ok(seen_orig[2] and seen_orig[2].target == "msg", "E486 -> ui2 msg (forced target)")

ui.msg.msg_show("emsg", { { 0, "Unknown font: x", 0 } }, false, true, false, 8, "")
ok(#seen_orig == 2, "Unknown font skipped")

ui.msg.msg_show("emsg", { { 0, "E5108: boom", 0 } }, false, true, false, 9, "")
ok(#seen_orig == 2, "nvim error not passed to ui2")
vim.wait(100, function() return #spy >= 2 end)
ok(spy[2] and spy[2].view == "toast" and spy[2].timeout == 123, "nvim error -> toast (scheduled, route opts)")

ui.msg.msg_show("", { { 0, "plain", 0 } }, false, true, false, 10, "")
ok(seen_orig[3] and seen_orig[3].target == nil, "unrouted msg_show passes through untouched")
ui.msg.msg_show("search_count", { { 0, "[1/2]", 0 } }, false, false, false, 11, "")
ok(seen_orig[4] and seen_orig[4].kind == "search_count", "passthrough kind")

-- progress via LspProgress
local events = {}
vim.api.nvim_create_autocmd("Progress", { callback = function(ev) table.insert(events, ev.data) end })
mr.setup({ views = { mini = { backend = "spy", tag = "mini" } } })
spy = {}
local function lsp(kind, extra)
  vim.api.nvim_exec_autocmds("LspProgress", { data = { client_id = 99, params = { token = "t", value = vim.tbl_extend("force", { kind = kind }, extra or {}) } } })
end
lsp("begin", { title = "Indexing", percentage = 0 })
lsp("report", { message = "a.py", percentage = 50 })
lsp("end", {})
ok(#spy == 2 and spy[1].text == "Indexing (0%)" and spy[2].done, "lsp progress begin/end (report throttled)")
ok(#events == 2 and events[2].status == "success", "Progress autocmd emitted for non-ui2 view")
ok(orig_notify_calls == 0, "orig vim.notify not called")

-- a throwing filter must not break routing
mr.setup({ views = { toast = { backend = "spy", tag = "toast" } }, routes = {
  { filter = function(m) return m.title:find("x") end, view = "skip" }, -- title is nil for msg_show
} })
spy = {}
local before = #seen_orig
ui.msg.msg_show("", { { 0, "after broken filter", 0 } }, false, true, false, 20, "")
ok(#seen_orig == before + 1, "throwing filter: message still reaches ui2")
vim.notify("still works", vim.log.levels.INFO, { title = "abc" })
ok(spy[#spy] and spy[#spy].text == "still works", "throwing filter: later messages still routed")
local lines = require("msgroute.log").lines()
ok(lines[#lines]:find("still works", 1, true) and lines[#lines]:find("default", 1, true), "log records route and view")
ok(lines[#lines - 1]:find("unrouted", 1, true), "log records unrouted msg_show")
mr.disable()
ok(vim.notify ~= require("msgroute.sources.notify").notify, "disable restores vim.notify")

-- nvim_notify: a view with `instance` sends through its own instance, created once
local sent, made = {}, {}
local function fake_instance(tag)
  return setmetatable({ notify = function() end }, { __call = function(_, m, _, o)
    table.insert(sent, { via = tag, text = m, render = o.render }); return { id = #sent } end })
end
package.loaded["notify"] = setmetatable({ instance = function(cfg, inherit)
  table.insert(made, { cfg = cfg, inherit = inherit }); return fake_instance("inst") end },
  { __call = function(_, m, _, o) table.insert(sent, { via = "global", text = m, render = o.render }); return { id = #sent } end })
mr.setup({ views = {
  plain = { backend = "nvim_notify" },
  corner = { backend = "nvim_notify", instance = { top_down = false, inherit = false } },
  given = { backend = "nvim_notify", instance = fake_instance("given") },
}, routes = {
  { filter = F.title("plain"), view = "plain" },
  { filter = F.title("corner"), view = "corner", opts = { render = "minimal" } },
  { filter = F.title("given"), view = "given" },
} })
vim.notify("a", vim.log.levels.INFO, { title = "plain" })
vim.notify("b", vim.log.levels.INFO, { title = "corner" })
vim.notify("c", vim.log.levels.INFO, { title = "corner" })
vim.notify("d", vim.log.levels.INFO, { title = "given" })
ok(sent[1] and sent[1].via == "global", "nvim_notify without instance uses the global notify")
ok(sent[2] and sent[2].via == "inst" and sent[3].via == "inst" and #made == 1, "instance created once and reused")
ok(made[1] and made[1].inherit == false and made[1].cfg.top_down == false and made[1].cfg.inherit == nil,
  "instance config passed through, inherit flag stripped")
ok(sent[2].render == "minimal", "route opts reach the instance")
ok(sent[4] and sent[4].via == "given", "an existing instance is used as is")
mr.disable()
vim.cmd(failed and "cq" or "qa!")
