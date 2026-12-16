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

## Example: replacing noice.nvim

This is a complete lazy.nvim setup that does without noice. It uses ui2 for messages, [tiny-cmdline.nvim](https://github.com/rachartier/tiny-cmdline.nvim) for a floating cmdline with blink.cmp completion, snacks for toasts, and msgroute for routing.

### What replaces what

| noice feature | replacement |
|---|---|
| cmdline popup (`command_palette`) | ui2 with tiny-cmdline, plus the blink adapter for the completion menu |
| `bottom_search` | tiny-cmdline's default: `/` and `?` stay at the bottom |
| `> ` prompt icon and popup colours | the `cmdline_show` wrapper below, plus highlight links |
| `notify` view | the msgroute `toast` view (snacks) |
| `mini` view | the msgroute `mini` view (ui2's `msg` window) |
| `routes` | msgroute `routes`, written with filter functions |
| LSP progress | msgroute's `lsp_progress` source: a line in the `mini` window that updates in place |
| `lsp.message` (`window/showMessage`) | `vim.notify`, so it goes through msgroute |
| `long_message_to_split`, `:Noice messages` | ui2's pager: `g<` or `:messages` |
| `lsp_doc_border` | `vim.o.winborder = "rounded"` |
| hover size | `vim.lsp.buf.hover({ max_width = 60, max_height = 40 })` |
| recording `@q`, `showcmd`, search count | statusline items. They have nowhere else to go when `cmdheight=0` (see below) |

### Plugins

```lua
local setup_tiny_cmdline = function()
    require("tiny-cmdline").setup({
        -- keep blink.cmp's cmdline menu anchored to the floating cmdline
        on_reposition = require("tiny-cmdline").adapters.blink,
        -- upper third, roughly where noice's popup sat
        position = { x = "50%", y = "33%" },
    })

    -- noice's colours: icon, border and title use DiagnosticSignInfo; the popup uses Normal
    local function cmdline_hl()
        vim.api.nvim_set_hl(0, "CmdlinePromptIcon", { link = "DiagnosticSignInfo" })
        vim.api.nvim_set_hl(0, "TinyCmdlineBorder", { link = "DiagnosticSignInfo" })
        vim.api.nvim_set_hl(0, "TinyCmdlineTitle", { link = "DiagnosticSignInfo" })
        vim.api.nvim_set_hl(0, "TinyCmdlineNormal", { link = "Normal" })
    end
    cmdline_hl()
    vim.api.nvim_create_autocmd("ColorScheme", { callback = cmdline_hl })

    -- "> " prompt. ui2 only highlights the line as Vimscript when it starts
    -- with ":", so pass ": " as the prompt and draw ">" over the ":". ui2
    -- measures the prompt itself, so the cursor stays in the right place.
    local ui = require("vim._core.ui2")
    local cmdline = require("vim._core.ui2.cmdline")
    local ns = vim.api.nvim_create_namespace("cmdline_prompt")
    local cmdline_show = cmdline.cmdline_show
    cmdline.cmdline_show = function(content, pos, firstc, ...)
        local colon = firstc == ":"
        local ret = cmdline_show(content, pos, colon and ": " or firstc, ...)
        local buf = ui.bufs.cmd
        if vim.api.nvim_buf_is_valid(buf) then
            vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
            if colon then
                pcall(vim.api.nvim_buf_set_extmark, buf, ns, cmdline.srow, 0, {
                    virt_text = { { ">", "CmdlinePromptIcon" } },
                    virt_text_pos = "overlay",
                    priority = 300,
                })
            end
        end
        return ret
    end
end

local setup_msgroute = function()
    local F = require("msgroute.filters")
    require("msgroute").setup({
        routes = {
            -- a chatty plugin goes to the mini window instead of a toast
            { filter = F.all(F.notify, F.title("whichpy", true)), view = "mini" },
            { filter = F.search_not_found, view = "mini" },
            -- drop noise from one particular GUI
            {
                filter = F.all(F.find("Unknown font: ", true), function()
                    return vim.env.NVIM_QT ~= nil
                end),
                view = "skip",
            },
            -- Neovim's own errors become toasts (noice: view_error = "notify")
            { filter = F.nvim_errors, view = "toast" },
        },
        -- defaults: notify -> toast, progress -> mini; any other message
        -- stays in ui2's msg window
    })
    vim.keymap.set("n", "<leader>xm", "<cmd>messages<cr>", { desc = "Messages" })
end

return {
    {
        "rachartier/tiny-cmdline.nvim",
        lazy = false,
        init = function()
            -- ui2 has to be enabled, and cmdheight set to 0, before UIEnter
            vim.o.cmdheight = 0
            -- show pending keys in the statusline (needs %S there, see below)
            vim.o.showcmdloc = "statusline"
            -- messages go to the msg window by default (noice's "mini")
            require("vim._core.ui2").enable({ msg = { targets = "msg" } })
        end,
        config = setup_tiny_cmdline,
    },
    {
        "georgeharker/msgroute.nvim",
        lazy = false,
        -- load after snacks (priority 1000) so msgroute wraps snacks' vim.notify
        priority = 999,
        dependencies = { "folke/snacks.nvim" },
        config = setup_msgroute,
    },
}
```

snacks needs `notifier = { enabled = true }`. You can drop it and leave toasts to nvim-notify or mini.notify instead: the `toast` view uses whichever of these is available.

The `cmdline_show` wrapper, like tiny-cmdline itself, relies on ui2 internals, so it may need updating as ui2 changes.

### Keeping noice switchable

To try this out while keeping noice one switch away, add `cond` to the specs:

```lua
local use_noice = vim.g.use_noice == true
-- noice.nvim:              cond = use_noice
-- tiny-cmdline, msgroute:  cond = not use_noice
```

### Statusline

With `cmdheight=0`, "recording @q", pending keys and the search count no longer appear on screen. Put them in the statusline instead. These snippets are framework-agnostic and work with heirline, lualine and the like:

```lua
-- pending keys (with showcmdloc=statusline): put %S next to the mode; %( %)
-- hides the group when it's empty
local mode = " " .. mode_name .. "%( %S%) "

-- macro recording
local recording = vim.fn.reg_recording() ~= "" and (" @" .. vim.fn.reg_recording() .. " ") or ""
vim.api.nvim_create_autocmd({ "RecordingEnter", "RecordingLeave" }, {
    -- RecordingLeave fires while reg_recording() is still set
    callback = vim.schedule_wrap(function()
        vim.cmd.redrawstatus()
    end),
})

-- search count, while hlsearch is active
local function search_count()
    if vim.v.hlsearch ~= 1 then
        return ""
    end
    local ok, sc = pcall(vim.fn.searchcount, { maxcount = 999, timeout = 50 })
    if not ok or (sc.total or 0) == 0 then
        return ""
    end
    return (" [%d/%s] "):format(sc.current, sc.incomplete == 2 and (">" .. sc.maxcount) or sc.total)
end

-- LSP and other progress (msgroute fires the Progress event for every backend)
local progress = vim.ui.progress_status()
```

## How it works

- **notify:** replaces `vim.notify`.
- **msg_show:** wraps `require("vim._core.ui2.messages").msg_show`. This is an internal ui2 function, the same kind tiny-cmdline.nvim wraps, so it may need updating as ui2 changes. Messages sent to a ui2 view are re-rendered in that view's target window. Messages that the ui2 backend sends itself are tagged with an `nvim_echo` id and steered to their target when they come back.
- **lsp_progress:** listens for `LspProgress`.

`:checkhealth msgroute` shows which sources are hooked in and which backend each view ended up using.

## Tests

```sh
nvim --clean --headless -l tests/smoke.lua
```
