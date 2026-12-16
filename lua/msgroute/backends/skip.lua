-- Drop the message.

local Backend = require("msgroute.backend").Backend

---@class msgroute.backends.Skip: msgroute.Backend
local Skip = Backend:extend("skip")
Skip.sync = true

function Skip:notify(_msg) end

function Skip:progress(_msg) end

return Skip
