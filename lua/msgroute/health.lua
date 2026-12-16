local M = {}

function M.check()
    local h = vim.health
    local config = require("msgroute.config")
    local router = require("msgroute.router")

    h.start("msgroute: sources")
    local s = config.options.sources
    local function src(name, enabled, active, hint)
        if not enabled then
            h.info(name .. ": disabled")
        elseif active then
            h.ok(name .. ": attached")
        else
            h.warn(name .. ": not attached", hint)
        end
    end
    src(
        "vim.notify",
        s.notify,
        require("msgroute.sources.notify").active(),
        { "something replaced vim.notify after msgroute; load msgroute after it" }
    )
    src(
        "ui2 msg_show",
        s.msg_show,
        require("msgroute.sources.msg_show").active(),
        { 'enable ui2: require("vim._core.ui2").enable({})' }
    )
    local lsp = s.lsp_progress
    src(
        "LspProgress",
        lsp == true or (type(lsp) == "table" and lsp.enabled ~= false),
        require("msgroute.sources.lsp_progress").active()
    )

    h.start("msgroute: views")
    local names = vim.tbl_keys(config.options.views)
    table.sort(names)
    for _, name in ipairs(names) do
        local view = config.options.views[name]
        local chain = type(view.backend) == "table" and table.concat(view.backend, ", ") or view.backend
        local b = router.view(name)
        if b then
            h.ok(("%s -> %s  (chain: %s)"):format(name, b.name, chain))
        else
            h.warn(("%s: no available backend (chain: %s)"):format(name, chain))
        end
    end

    h.start("msgroute: routing")
    h.info(("%d route(s)"):format(#config.options.routes))
    for event, view in pairs(config.options.defaults) do
        h.info(("default for %s: %s"):format(event, view))
    end
end

return M
