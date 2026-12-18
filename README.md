# msgroute.nvim

Route Neovim's messages with plain Lua functions. It handles `vim.notify`, the messages shown by Neovim's built-in ui2 message system, and LSP progress, and sends each one to a **view**. A view is a toast (msgroute's own [stacked toasts](#stacked-toasts), snacks, nvim-notify or mini.notify) or one of ui2's own windows: `msg`, `pager` or `cmd`.

It's meant for setups that rely on Neovim 0.12's ui2 instead of noice.nvim, but still want noice-style routing. For example, errors can show as toasts while chatter goes to the small message window that disappears on its own.

Requires Neovim ≥ 0.12. Tested on 0.12.7 and 0.13.0. The `msg_show` source and the `ui2` backend need ui2 to be enabled:

```lua
vim.o.cmdheight = 0
require("vim._core.ui2").enable({ msg = { targets = "msg" } })
```

On 0.13, ui2 takes how long messages stay up, and the window heights, from the `'messagesopt'` option (e.g. `set messagesopt+=timeout:4000`) rather than from `enable()`.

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

A filter is any function that takes a message and returns true to match it:

```lua
{ filter = function(msg) return msg.event == "notify" and msg.level >= vim.log.levels.WARN end, view = "toast" }
```

`require("msgroute.filters")` provides builders and combinators for common cases. Each one returns a filter, so they compose:

```lua
local F = require("msgroute.filters")
F.all(F.msg_show, F.kind("emsg"), F.find("E486:", true))
```

#### The message

What a filter sees depends on where the message came from (`msg.event`):

| field | `"notify"` (`vim.notify`) | `"msg_show"` (Neovim's own messages, via ui2) | `"progress"` (LSP progress) |
|---|---|---|---|
| `kind` | `"notify"` | the [message kind](#message-kinds) | `"lsp"`, or `"progress"` for another plugin's `nvim_echo` progress |
| `text` | the message | the message chunks joined together | `"<title> <message> (NN%)"` |
| `level` | the level passed in (`INFO` if none) | worked out from `kind`: `emsg`, `echoerr`, `lua_error` and `rpc_error` are `ERROR`, `wmsg` is `WARN`, everything else is `INFO` | `INFO` |
| `title` | `opts.title` | always `nil` | the LSP client name |
| `id` | `opts.id` | the ui2 message id | stable for each progress task |
| `opts` | the `opts` table passed in | `{}` | `{}` |
| `progress` | `nil` | `nil` | `{ status, percent, source, title, message, done }` |

`text` is never nil. `title` and `progress` are often nil, so check for nil before indexing them: `msg.title and msg.title:find(...)`. The `title()` and `source()` builders already do.

#### Builders

| builder | matches when |
|---|---|
| `event(...)` | `msg.event` is one of the arguments: `"notify"`, `"msg_show"`, `"progress"` |
| `kind(...)` | `msg.kind` is one of the arguments, e.g. `F.kind("emsg", "echoerr")` |
| `find(pattern, plain?)` | `msg.text` matches a [Lua pattern](https://www.lua.org/manual/5.1/manual.html#5.4.1). Pass `plain = true` to match a substring literally, which is easier for text with `.`, `%`, `(`, `[` or `-` in it |
| `title(pattern, plain?)` | `msg.title` matches. Never matches when there is no title (all `msg_show` messages) |
| `source(pattern)` | `msg.progress.source` (the LSP client name) matches a Lua pattern |
| `min_level(level)` | `msg.level >= level`, i.e. this severity or worse. `F.min_level(vim.log.levels.WARN)` matches warnings and errors |
| `max_level(level)` | `msg.level <= level`, i.e. this severity or milder |
| `lines_over(n)` | `msg.text` has more than `n` lines |

Combinators: `all(f, ...)` matches when every filter does, `any(f, ...)` when at least one does, and `negate(f)` inverts a filter.

#### Ready-made filters

| filter | equivalent to |
|---|---|
| `notify`, `msg_show`, `progress` | `event("notify")`, `event("msg_show")`, `event("progress")` |
| `errors` | `min_level(ERROR)` |
| `warnings` | `min_level(WARN)`: warnings and errors |
| `nvim_errors` | `all(msg_show, errors)`: Neovim's own errors, not `vim.notify` |
| `search_not_found` | `all(kind("emsg"), find("E486:", true))` |
| `written` | a `msg_show` message containing `NNL, NNB`, as in `"foo.lua" 42L, 1234B written` |
| `undo` | `kind("undo")`, or text like `1 change; before #3`, `3 fewer lines`, `2 more lines` |

#### Message kinds

These are the `kind` values for `msg_show` messages, from `:help ui-messages`:

| kind | from |
|---|---|
| `emsg` | errors (`E123: …`, `:throw`) |
| `echoerr` | `:echoerr` |
| `lua_error` | an error in `:lua` code |
| `rpc_error` | an error response from `rpcrequest()` |
| `wmsg` | warnings ("search hit BOTTOM", `W10`, …) |
| `echo` | `:echo` |
| `echomsg` | `:echomsg` |
| `lua_print` | `print()` from Lua |
| `list_cmd` | list output from `:ls`, `:set`, `:hi`, … |
| `shell_cmd`, `shell_out`, `shell_err`, `shell_ret` | `:!cmd`: the command, its stdout, its stderr and its return code |
| `undo` | `:undo` / `:redo` |
| `quickfix` | quickfix navigation |
| `completion` | insert-mode completion messages |
| `verbose` | `'verbose'` output |
| `progress` | another plugin's `nvim_echo(..., { kind = "progress" })` |
| `""` | unknown. Many messages, including write confirmations, have no kind |

Some kinds never reach filters. `passthrough_kinds` (default: `search_cmd`, `search_count`, `empty`, `wildlist`, `confirm`, `confirm_sub`, `return_prompt`) are always left to ui2, because ui2 draws them specially. Change the setting to route them anyway, at your own risk.

#### Finding out what a message is

`:MsgRoute log` opens the last 200 messages with their event, kind, level, title and text, plus the route that matched (`route 3`, `default`, `unrouted`, `passthrough_kinds`) and the view and backend that showed it (`toast:snacks`). Make the message happen, open the log, and write a filter for the row you see. `:MsgRoute clear` empties the log, and `log = { size = N }` in `setup()` changes how many messages it keeps.

#### Rules for filter functions

- **Keep them quick, and free of side effects.** A filter for a `msg_show` message runs inside ui2's message handler, while Neovim is drawing the screen. Don't echo or notify, and don't redraw, change windows or change buffers from inside a filter. A `view` function has to follow the same rules.
- **Errors are contained.** If a filter or `view` function throws an error, that message is treated as not matching. msgroute reports the error once with `nvim_echo`, then skips that route until `setup()` runs again. Other routes and other messages carry on as normal.
- **Routes are checked in order**, so put the specific routes (one plugin, one error number) above the broad ones (`nvim_errors`, `warnings`).

### Views

```lua
views = {
    toast = { backend = { "snacks", "nvim_notify", "mini_notify", "ui2" } },
    mini  = { backend = { "ui2", "mini_notify", "snacks", "nvim_notify" }, target = "msg" },
    stack      = { backend = "stack", stack = "top_right", style = "card" },
    stack_mini = { backend = "stack", stack = "bottom_right", style = "line", timeout = 2000 },
    pager = { backend = "ui2", target = "pager" },
    cmd   = { backend = "ui2", target = "cmd" },
    skip  = { backend = "skip" },
}
```

`backend` is either one backend or a list of them. With a list, the first backend that's available is used. Any other keys are passed to the backend as options. All backends accept `timeout`. The snacks backend also takes `style` and `notify = {...}`. The nvim_notify backend takes `notify = {...}` and `instance`. The `stack` backend's options are described in [Stacked toasts](#stacked-toasts).

Several views can share a backend with different options, so a message's look is chosen by its route. For example, a quieter toast for chatty plugins:

```lua
views = {
    quiet = { backend = "snacks", style = "minimal" },
},
routes = {
    { filter = F.all(F.notify, F.title("whichpy", true)), view = "quiet" },
},
```

snacks and mini.notify each keep a single stack, so every view that uses them shares one corner. msgroute's own `stack` backend has a stack per corner (see [Stacked toasts](#stacked-toasts)). nvim-notify can also run several: give a view its own `instance` (a `notify.Config` table, created on first use and inheriting the global config unless `inherit = false`, or an instance from `require("notify").instance()`) to show its messages in a separate stack, e.g. growing up from the bottom right:

```lua
views = {
    corner = {
        backend = "nvim_notify",
        instance = { top_down = false, render = "minimal", stages = "static" },
    },
},
```

### Backends

The built-in backends are `stack`, `ui2`, `echo`, `snacks`, `nvim_notify`, `mini_notify` and `skip`. To write your own:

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

## Stacked toasts

The `stack` backend is msgroute's own notification windows, with no other plugin needed. Each message is a small floating window (a *toast*). Toasts pile up from a corner of the screen, which is a *stack*, and each one is drawn in a *style*. Stacks and styles are plain tables with names, so different routes can put messages in different corners and give them different looks.

### Setup

Point routes (or `defaults`) at a view that uses the `stack` backend. Two such views are built in: `stack` (cards at the top right) and `stack_mini` (single lines at the bottom right, kept above ui2's message window).

```lua
local F = require("msgroute.filters")
require("msgroute").setup({
    defaults = { notify = "stack" },
    routes = {
        { filter = F.nvim_errors, view = "stack", opts = { timeout = 5000 } },
        { filter = F.all(F.notify, F.title("whichpy", true)), view = "stack_mini" },
    },
})

vim.api.nvim_create_user_command("Notifications", require("msgroute").history, {})
vim.keymap.set("n", "<leader>n", function() require("msgroute").dismiss() end, { desc = "Dismiss notifications" })
```

A view that uses the `stack` backend takes these options:

| option | default | |
|---|---|---|
| `stack` | `"top_right"` | Which stack (corner) its toasts go to |
| `style` | `"card"` | A style name, or a style table (see [Styles](#styles)) |
| `timeout` | `3000` | Milliseconds before the toast closes. `false` (or `0`) keeps it until dismissed |
| `keep` | | `fun(msg): boolean`. While it returns true, the toast stays past its timeout (checked each time the timeout runs out) |
| `icons` | | Per-level icons for this view (see [Icons](#icons)) |
| `history` | `true` | `false` leaves this view's toasts out of the history |
| `running_icon`, `done_icon` | spinner, check mark | Icons for progress while it runs and when it's done |

Like any view option, these can also be set for a single route with `opts`, for example `{ filter = ..., view = "stack", opts = { style = "loud", timeout = false } }`. An `icon` in a `vim.notify` call's options (`vim.notify(text, level, { icon = "..." })`) replaces the level icon for that message.

```lua
views = {
    stack = {
        backend = "stack",
        stack = "top_right",
        style = "card",
        -- keep toasts up while typing a command
        keep = function() return vim.fn.getcmdpos() > 0 end,
    },
    -- a second look for chatty plugins, in its own corner
    quiet = { backend = "stack", stack = "bottom_left", style = "line", timeout = 1500, history = false },
},
```

### Stacks

A stack is a corner that toasts pile up from. The oldest toast sits nearest the corner and newer ones are added further out. When a toast doesn't fit on the screen it's hidden, and it appears once older toasts close and make room.

Built in:

| stack | |
|---|---|
| `top_right` | `{ anchor = "NE" }` |
| `bottom_right` | `{ anchor = "SE", avoid_msg = true }` |
| `top_left` | `{ anchor = "NW" }` |
| `bottom_left` | `{ anchor = "SW" }` |

Add your own, or redefine one of these, under `stack.stacks`:

```lua
require("msgroute").setup({
    stack = {
        stacks = {
            -- leave room for a bottom winbar, and space the toasts out
            bottom_right = { anchor = "SE", avoid_msg = true, margin = { bottom = 1, right = 2 }, gap = 1 },
            -- a new stack: top left, clear of a sidebar such as a file tree
            left = { anchor = "NW", margin = { top = 1, left = 32 } },
        },
    },
})
```

| field | default | |
|---|---|---|
| `anchor` | required | `"NE"`, `"SE"`, `"NW"` or `"SW"`: the corner, and so which way the stack grows |
| `margin` | `{ top = 0, right = 1, bottom = 0, left = 1 }` | Cells kept free at each edge. The tabline, statusline and cmdline are always kept clear on top of this |
| `gap` | `0` | Empty rows between toasts |
| `avoid_msg` | `false` | Sit above ui2's message window while it's showing, and move back down when it closes |
| `zindex` | `150` | For toasts in this stack |

A stack given in `stack.stacks` replaces a built-in one with the same name entirely (the tables aren't merged), so include `anchor`.

### Styles

A style describes one toast. Two are built in:

```lua
card = {                      -- bordered box, icon + title on the border
    title = "border",
    icon = "title",
    padding = 1,
    width = { min = 30, max = 0.4 },
    max_height = 10,
},
line = {                      -- one borderless line, icon + title inline, right-aligned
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
```

| field | default | |
|---|---|---|
| `base` | | Name of a style to start from. Its fields are copied and this style's fields replace them |
| `border` | `'winborder'`, or `"rounded"` | Any `nvim_open_win()` border: `"none"`, `"single"`, `"rounded"`, a list of characters, ... |
| `title` | | Where the message title goes: `"border"` (on the top border), `"inline"` (before the text, as `title: `) or `false` |
| `title_pos` | `"left"` | `"left"`, `"center"` or `"right"`, for a title on the border |
| `icon` | | Where the level icon goes: `"title"` (on the border, before the title), `"inline"` (before the text) or `false` |
| `icons` | | Per-level icons for this style (see [Icons](#icons)) |
| `align` | `"left"` | `"right"` right-aligns lines that are narrower than the toast |
| `padding` | `0` | Spaces either side of the text |
| `width` | `{ min = 1, max = 0.4 }` | Toast width in columns. A `max` below 1 is a fraction of `'columns'`. The toast is as wide as its widest line (or its title), within these limits. Longer lines wrap |
| `max_height` | `10` | Rows of text before the rest is cut off |
| `winblend` | `0` | Transparency, as `'winblend'` |
| `hl` | | Highlight overrides: a table, or a function (see [Highlights](#highlights)) |
| `render` | | A function that builds the text itself (see [Render functions](#render-functions)) |

With `border = "none"` there's no border to put things on, so `title = "border"` and `icon = "title"` act like `"inline"`.

Define styles under `stack.styles` and use them by name. `base` keeps a variant short:

```lua
require("msgroute").setup({
    stack = {
        styles = {
            -- a card with a grey border and the title centred
            subtle = { base = "card", title_pos = "center", hl = { border = "Comment" } },
            -- a card with no icon and a square border
            plain = { base = "card", icon = false, border = "single" },
            -- a narrow line style for the left side
            ticker = { base = "line", align = "left", width = { max = 40 } },
        },
    },
    views = {
        subtle = { backend = "stack", style = "subtle" },
    },
})
```

A style in `stack.styles` with the same name as a built-in one (`card` or `line`) replaces it, so changing `card` there changes the `stack` view's look too.

`base` copies the named style's fields one level deep: a table such as `width` or `hl` replaces the base's table rather than merging with it. In the `ticker` example above, `width` is now `{ max = 40 }`, so `min` falls back to its default. A style can also be given inline in a view or route, `style = { base = "card", ... }`, without a name.

#### Highlights

Each toast is coloured with four groups, chosen by the message's level (`Error`, `Warn`, `Info`, `Debug` or `Trace`):

| group | default link | |
|---|---|---|
| `MsgrouteStackBody<Level>` | `NormalFloat` | The window background and the message text |
| `MsgrouteStackBorder<Level>` | `Diagnostic<Level>` | The border |
| `MsgrouteStackTitle<Level>` | `Diagnostic<Level>` | The title |
| `MsgrouteStackIcon<Level>` | `Diagnostic<Level>` | The level icon |

`Debug` and `Trace` link to `Comment`, because there's no `DiagnosticDebug`. The links are defaults, so a colorscheme or your config can set the groups directly.

A style's `hl` picks other groups for its toasts. As a table it applies to every level:

```lua
subtle = { base = "card", hl = { border = "FloatBorder", title = "Title" } },
```

As a function it's called for each toast with the message and a context, and returns the groups to change. Anything it leaves out keeps its usual group:

```lua
loud = {
    base = "card",
    hl = function(msg, ctx)
        -- ctx.level: "Error", "Warn", ...; ctx.hl: the groups the toast would use
        if msg.level == vim.log.levels.ERROR then
            return { body = "DiagnosticVirtualTextError", border = "DiagnosticError" }
        end
        return {}
    end,
},
```

The keys are `body`, `border`, `title` and `icon`.

#### Icons

The level icon is looked up in this order, and the first one that sets that level wins:

1. the `icon` in a `vim.notify` call's options (for that message only)
2. the view's `icons`
3. the style's `icons`
4. `stack.icons` in the config
5. the built-in icons (Nerd Font glyphs)

Each set maps level names to an icon. An icon is a string, or a function that's given the message and returns one:

```lua
require("msgroute").setup({
    stack = {
        -- Nerd Font glyphs as \u{} escapes (pasted glyphs work too)
        icons = {
            Error = "\u{f057} ",
            Warn = "\u{f071} ",
            Info = "\u{f05a} ",
            Debug = "\u{f188} ",
            Trace = "\u{f040} ",
        },
        styles = {
            -- no icons except for errors
            quiet = { base = "line", icons = { Warn = "", Info = "", Debug = "", Trace = "" } },
            -- an icon per plugin, by the message's title
            per_source = {
                base = "card",
                icons = {
                    Info = function(msg)
                        return ({ git = "\u{e702} ", lsp = "\u{f085} " })[msg.title] or "\u{f05a} "
                    end,
                },
            },
        },
    },
})
```

Include a trailing space in an icon if you want a gap after it. An empty string shows no icon for that level, and `icon = false` in a style turns icons off for every level.

#### Render functions

For full control of the text, give a style a `render` function. It's called with the message and the same context as `hl` (`ctx.level`, `ctx.icon`, `ctx.title` and `ctx.hl`, the resolved groups), and returns the toast's lines. Each line is a list of `{ text, highlight group }` chunks, as for `nvim_echo()`:

```lua
badge = {
    base = "line",
    render = function(msg, ctx)
        return {
            { { " " .. ctx.level:upper() .. " ", "Visual" }, { " " .. msg.text, ctx.hl.body } },
        }
    end,
},
```

The style's other fields still apply: the border (and its title and icon, if they're placed on it), width, padding, alignment, `max_height` and `winblend`. Only the text inside the window comes from `render`, so put any inline title or icon in the lines yourself.

### History

Every toast is kept in a history. `require("msgroute").history()` (or `:MsgRoute history`) toggles a window that lists them, newest first: time, icon, level, title and message, coloured like the toasts. `q` or `<Esc>` closes it.

A message that updates in place (same id) has one entry. For progress, only the outcome is kept, not every update. A view with `history = false` keeps its toasts out of the history.

```lua
require("msgroute").setup({
    stack = {
        history = {
            size = 200,          -- entries kept
            date_format = "%R",  -- os.date() format for the time
            width = 0.6,         -- window size, as fractions of the editor
            height = 0.6,
            border = nil,        -- defaults to 'winborder', or "rounded"
        },
    },
})
```

The window uses `MsgrouteHistory` (linked to `NormalFloat`), `MsgrouteHistoryBorder` (`FloatBorder`), `MsgrouteHistoryDate` (`Special`) and `MsgrouteHistoryTitle` (`Title`). `require("msgroute.stack").get_history()` returns the entries, oldest first, and `clear_history()` empties it.

### Dismissing

`require("msgroute").dismiss()` closes every toast. `dismiss("bottom_right")` closes only that stack's toasts. Both take the name of a stack, not of a view.

### Progress

A progress message shows as a toast that updates in place: the `running_icon`, the percentage, the current detail and the source (e.g. the LSP client). It has no timeout while it runs. When it finishes it switches to the `done_icon` and closes after the view's `timeout`, or 2 seconds.

### Behaviour notes

- Toasts don't take focus and can't be entered.
- They're re-placed when the editor is resized, and reopened in the new tab when you switch tabs.
- A stack with `avoid_msg` follows ui2's message window by wrapping two internal ui2 functions (`set_pos` and `msg:clear`), the same way the `msg_show` source does. Like that source, it may need updating as ui2 changes.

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
- **stack backend:** each toast is a floating window placed by its stack. Bottom stacks with `avoid_msg` also wrap ui2's internal `set_pos` and `msg:clear` to follow the message window.

`:checkhealth msgroute` shows which sources are hooked in and which backend each view ended up using.

## Tests

```sh
nvim --clean --headless -l tests/smoke.lua
nvim --clean --headless -l tests/stack.lua
```
