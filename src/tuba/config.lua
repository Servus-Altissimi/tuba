-- Where tuba keeps its credentials. One directory, two files:
--   client_secret.json   OAuth client from Google Cloud console (you supply it)
--   youtube.token.json   access + refresh token written by `tuba auth`
local M = {}

M.VERSION = "0.1.0"

function M.dir()
  local d = os.getenv("TUBA_DIR")
  if d and d ~= "" then return d end
  local xdg = os.getenv("XDG_CONFIG_HOME")
  if xdg and xdg ~= "" then return xdg .. "/tuba" end
  return (os.getenv("HOME") or os.getenv("USERPROFILE") or ".") .. "/.config/tuba"
end

function M.client_secret_path()
  return M.dir() .. "/client_secret.json"
end

function M.token_path()
  return M.dir() .. "/youtube.token.json"
end

function M.read_file(path)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local s = f:read("a")
  f:close()
  return s
end

function M.write_file(path, s)
  local f, err = io.open(path, "wb")
  if not f then return nil, err end
  f:write(s)
  f:close()
  return true
end

function M.file_size(path)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local size = f:seek("end")
  f:close()
  return size
end

return M
