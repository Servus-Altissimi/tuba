local mcp = require("rocksmcp")
local config = require("tuba.config")

local M = { VERSION = config.VERSION }

function M.server()
  local srv = mcp.server{
    name = "tuba",
    version = config.VERSION,
    instructions = "YouTube uploads, metadata updates, listings and analytics for one channel. " ..
      "Call whoami first; if not authorized, call authorize (or tell the user to run `tuba auth`). " ..
      "Prefer dry_run = true on upload_video and video_update to review the request before sending it.",
  }
  require("tuba.tools").register(srv)
  return srv
end

return M
