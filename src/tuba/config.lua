-- Where tuba keeps its credentials. One directory per profile under the base
-- ($XDG_CONFIG_HOME/tuba or ~/.config/tuba), three files:
--   client_secret.json   OAuth client from Google Cloud console (you supply it)
--   youtube.token.json   access + refresh token written by `tuba auth`
--   defaults.json        upload defaults for that channel (see tuba.profile)
-- The profile is the running tool's `profile` argument, else $TUBA_PROFILE,
-- else "default". $TUBA_DIR names a profile directory outright and wins over
-- the environment default; an explicit profile argument wins over both.
local M = {}

M.VERSION = "0.1.0"
M.DEFAULT_PROFILE = "default"

-- set by the tool wrapper for the duration of one call
M.current = nil

function M.base()
  local xdg = os.getenv("XDG_CONFIG_HOME")
  if xdg and xdg ~= "" then return xdg .. "/tuba" end
  return (os.getenv("HOME") or os.getenv("USERPROFILE") or ".") .. "/.config/tuba"
end

function M.valid_profile(name)
  return type(name) == "string" and name:match("^[%w][%w._-]*$") ~= nil
end

function M.profile()
  if M.current then return M.current end
  local env = os.getenv("TUBA_PROFILE")
  if env and env ~= "" then return env end
  return M.DEFAULT_PROFILE
end

function M.dir()
  if not M.current then
    local d = os.getenv("TUBA_DIR")
    if d and d ~= "" then return d end
  end
  return M.base() .. "/" .. M.profile()
end

function M.client_secret_path()
  return M.dir() .. "/client_secret.json"
end

function M.token_path()
  return M.dir() .. "/youtube.token.json"
end

function M.defaults_path()
  return M.dir() .. "/defaults.json"
end

function M.ledger_path()
  return M.dir() .. "/ledger.jsonl"
end

local function shell_quote(s)
  return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end
M.shell_quote = shell_quote

function M.exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

function M.is_dir(path)
  return os.execute("test -d " .. shell_quote(path)) == true
end

function M.mkdir(path)
  return os.execute("mkdir -p " .. shell_quote(path)) == true
end

-- the profile a symlinked profile directory points at, else nil
function M.alias_of(path)
  if os.execute("test -L " .. shell_quote(path)) ~= true then return nil end
  local p = io.popen("readlink " .. shell_quote(path))
  if not p then return nil end
  local target = p:read("*l")
  p:close()
  return target and target:match("([^/]+)/?$") or nil
end

function M.chmod600(path)
  os.execute("chmod 600 " .. shell_quote(path) .. " 2>/dev/null")
end

-- names of the profile directories under the base, sorted
function M.profiles()
  local out = {}
  local p = io.popen("ls -1 " .. shell_quote(M.base()) .. " 2>/dev/null")
  if not p then return out end
  for name in p:lines() do
    if M.valid_profile(name) and M.is_dir(M.base() .. "/" .. name) then out[#out + 1] = name end
  end
  p:close()
  table.sort(out)
  return out
end

function M.read_file(path)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local s = f:read("a")
  f:close()
  return s
end

-- Replaces the file only once the new one is complete, so a full disk cannot
-- eat a token. Nobody else can read it, not even while it is written.
function M.write_file(path, s)
  local tmp = path .. ".tmp"
  local f, err = io.open(tmp, "wb")
  if not f then return nil, err end
  M.chmod600(tmp)
  local ok
  ok, err = f:write(s)
  if ok then ok, err = f:close() else f:close() end
  if ok then ok, err = os.rename(tmp, path) end
  if not ok then
    os.remove(tmp)
    return nil, err
  end
  return true
end

function M.append_file(path, s)
  local f, err = io.open(path, "ab")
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
