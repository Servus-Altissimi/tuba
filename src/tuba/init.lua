local mcp = require("rocksmcp")
local config = require("tuba.config")

local M = { VERSION = config.VERSION }

function M.server()
  local srv = mcp.server{
    name = "tuba",
    version = config.VERSION,
    instructions = "YouTube uploads. Call whoami first; if not authorized, call authorize " ..
      "(or tell the user to run `tuba auth`). Prefer upload_video with dry_run = true " ..
      "to review the request before spending upload quota.",
  }
  require("tuba.tools").register(srv)
  return srv
end

return M
