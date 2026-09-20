local json = require("dkjson")

local M = {}

function M.fail(msg) error(msg, 0) end

-- nil for a missing value and for JSON null
function M.given(v)
  if v == json.null then return nil end
  return v
end

function M.copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = M.copy(x) end
  return setmetatable(out, getmetatable(v))
end

-- tag a table so an empty one still encodes as [] or {}
function M.array(t) return setmetatable(t, { __jsontype = "array" }) end
function M.object(t) return setmetatable(t, { __jsontype = "object" }) end

return M
