# msgroute.nvim

Route Neovim's messages with plain Lua functions. It handles `vim.notify`, the messages shown by Neovim's built-in ui2 message system, and LSP progress, and sends each one to a **view**. A view is a toast (snacks, nvim-notify or mini.notify) or one of ui2's own windows: `msg`, `pager` or `cmd`.

It's meant for setups that rely on Neovim 0.12's ui2 instead of noice.nvim, but still want noice-style routing. For example, errors can show as toasts while chatter goes to the small message window that disappears on its own.

Requires Neovim ≥ 0.12. The `msg_show` source and the `ui2` backend need ui2 to be enabled:

```lua
vim.o.cmdheight = 0
require("vim._core.ui2").enable({ msg = { targets = "msg" } })
```

## Setup

```lua
local F = require("msgroute.filters")
require("msgroute").setup({
    routes = {
        { filter = F.all(F.notify, F.title("whichpy", true)), view = "mini" },
        { filter = F.search_not_found, view = "mini" },
        { filter = F.written, view = "skip" },
        { filter = F.nvim_errors, view = "toast", opts = { timeout = 5000 } },
        -- any function works
        { filter = function(msg) return msg.text:find("^%[copilot%]") ~= nil end, view = "mini" },
    },
})
```

Load it after anything else that replaces `vim.notify`, such as snacks or nvim-notify. Messages that no route catches fall back to whatever `vim.notify` was in place before msgroute.

### Routes

Routes are checked in order and the first match wins.

| field | |
|---|---|
| `filter` | `fun(msg): boolean`. Leave it out to match everything |
| `view` | A view name, or `fun(msg): string?`. Returning nil skips the route |
| `opts` | Merged into `msg.opts` for that view, e.g. `{ timeout = 1000 }` |
| `continue` | Keep checking later routes as well, so one message can show in several views |

When no route matches, `defaults[event]` applies: `notify → "toast"` and `progress → "mini"`. `msg_show` has no default, so ui2 handles those messages as usual.

### Filters

Filters are just functions. `msgroute.filters` provides builders: `event(...)`, `kind(...)`, `find(pat, plain)`, `title(pat, plain)`, `source(pat)`, `min_level(l)`, `max_level(l)`, `lines_over(n)`. It also provides combinators: `all(...)`, `any(...)`, `negate(f)`. A few filters are ready-made: `errors`, `warnings`, `notify`, `msg_show`, `progress`, `nvim_errors`, `search_not_found`, `written`, `undo`.

A message (`msgroute.Message`) has these fields:

- `event`: `"notify"`, `"msg_show"` or `"progress"`
- `kind`: the `msg_show` kind (such as `emsg` or `wmsg`), `"notify"` or `"lsp"`
- `text`, `level`, `title`, `id`, `opts`, `history`
- `progress`: `{ status, percent, source, title, message, done }`

### Views

```lua
views = {
    toast = { backend = { "snacks", "nvim_notify", "mini_notify", "ui2" } },
    mini  = { backend = { "ui2", "mini_notify", "snacks", "nvim_notify" }, target = "msg" },
    pager = { backend = "ui2", target = "pager" },
    cmd   = { backend = "ui2", target = "cmd" },
    skip  = { backend = "skip" },
}
```

`backend` is either one backend or a list of them. With a list, the first backend that's available is used. Any other keys are passed to the backend as options. All backends accept `timeout`. The snacks backend also takes `style` and `notify = {...}`.

### Backends

The built-in backends are `ui2`, `echo`, `snacks`, `nvim_notify`, `mini_notify` and `skip`. To write your own:

```lua
local mr = require("msgroute")
local Mine = mr.Backend:extend("mine")
function Mine:available() return true end
function Mine:notify(msg) --[[ show msg.text ]] end
function Mine:progress(msg) --[[ update by msg.id; msg.progress.done on the last ]] end
mr.register_backend("mine", Mine)
```

A file at `lua/msgroute/backends/<name>.lua` is also found by name.

### Progress

LSP progress is turned into progress messages with a stable `id` for each task. The `ui2` backend sends these with `nvim_echo(kind="progress")`, so the line updates in place. Other backends fire the `Progress` autocmd themselves when `progress.emit_event` is set. Either way, `vim.ui.progress_status()` works in a statusline.

## How it works

- **notify:** replaces `vim.notify`.
- **msg_show:** wraps `require("vim._core.ui2.messages").msg_show`. This is an internal ui2 function, the same kind tiny-cmdline.nvim wraps, so it may need updating as ui2 changes. Messages sent to a ui2 view are re-rendered in that view's target window. Messages that the ui2 backend sends itself are tagged with an `nvim_echo` id and steered to their target when they come back.
- **lsp_progress:** listens for `LspProgress`.

`:checkhealth msgroute` shows which sources are hooked in and which backend each view ended up using.

## Tests

```sh
nvim --clean --headless -l tests/smoke.lua
```
