-- Google OAuth 2.0 for an installed app: loopback redirect, offline refresh
-- token, tokens cached on disk. Nothing here talks to YouTube itself.
local json = require("dkjson")
local socket = require("socket")
local http = require("tuba.http")
local config = require("tuba.config")

local M = {}

M.SCOPES = {
  "https://www.googleapis.com/auth/youtube.upload",
  "https://www.googleapis.com/auth/youtube",
}
M.NOW = os.time
M.LOGIN_TIMEOUT = 300

local NOT_AUTHORIZED = "Not authorized. Run `tuba auth` (or the authorize tool) first."

local shell_quote = config.shell_quote

-- best effort, detached so a freshly started browser does not block us;
-- returns true when a launcher exists
function M.OPEN_BROWSER(url)
  for _, launcher in ipairs({ "xdg-open", "open" }) do
    if os.execute("command -v " .. launcher .. " >/dev/null 2>&1") then
      os.execute(launcher .. " " .. shell_quote(url) .. " >/dev/null 2>&1 &")
      return true
    end
  end
  return false
end

function M.load_secret(path)
  path = path or config.client_secret_path()
  local raw, err = config.read_file(path)
  if not raw then
    error(("No OAuth client at %s (%s). Create a Desktop app OAuth client in " ..
      "Google Cloud console, enable YouTube Data API v3, download the JSON " ..
      "and save it there (or set TUBA_DIR)."):format(path, err), 0)
  end
  local data = json.decode(raw)
  local c = type(data) == "table" and (data.installed or data.web) or nil
  if type(c) ~= "table" or not c.client_id or not c.client_secret then
    error("Unrecognized client secret file: " .. path, 0)
  end
  return {
    client_id = c.client_id,
    client_secret = c.client_secret,
    auth_uri = c.auth_uri or "https://accounts.google.com/o/oauth2/auth",
    token_uri = c.token_uri or "https://oauth2.googleapis.com/token",
  }
end

function M.load_token(path)
  path = path or config.token_path()
  local raw = config.read_file(path)
  if not raw then return nil end
  local tok = json.decode(raw)
  if type(tok) ~= "table" or not tok.refresh_token then return nil end
  return tok
end

function M.save_token(tok, path)
  path = path or config.token_path()
  assert(config.write_file(path, json.encode(tok, { indent = true })))
  config.chmod600(path)
  return path
end

-- Make the current profile directory usable for a login: create it, and when
-- it has no OAuth client yet, copy the default profile's (one Google Cloud
-- client serves every channel of the account).
function M.prepare_profile()
  local dir = config.dir()
  if not config.is_dir(dir) and not config.mkdir(dir) then
    error("Cannot create " .. dir, 0)
  end
  local secret = config.client_secret_path()
  if config.exists(secret) then return dir end
  local from = config.base() .. "/" .. config.DEFAULT_PROFILE .. "/client_secret.json"
  if from ~= secret and config.exists(from) then
    assert(config.write_file(secret, assert(config.read_file(from))))
    config.chmod600(secret)
  end
  return dir
end

function M.auth_url(secret, redirect_uri, state)
  return secret.auth_uri .. "?" .. http.encode_query{
    client_id = secret.client_id,
    redirect_uri = redirect_uri,
    response_type = "code",
    scope = table.concat(M.SCOPES, " "),
    access_type = "offline",
    prompt = "consent",
    state = state,
  }
end

local function token_request(secret, form)
  local res, err = http.request{
    method = "POST",
    url = secret.token_uri,
    headers = { ["content-type"] = "application/x-www-form-urlencoded" },
    body = http.encode_query(form),
  }
  if not res then error("Token request failed: " .. err, 0) end
  local data = json.decode(res.body)
  if res.status ~= 200 or type(data) ~= "table" or not data.access_token then
    local why = type(data) == "table" and (data.error_description or data.error) or res.body
    error(("Token request rejected (HTTP %d): %s"):format(res.status, tostring(why)), 0)
  end
  return data
end

local function with_expiry(data, old)
  return {
    access_token = data.access_token,
    refresh_token = data.refresh_token or (old and old.refresh_token),
    token_type = data.token_type or "Bearer",
    scope = data.scope or (old and old.scope),
    expires_at = M.NOW() + (tonumber(data.expires_in) or 3600),
  }
end

function M.exchange(secret, code, redirect_uri)
  local data = token_request(secret, {
    code = code,
    client_id = secret.client_id,
    client_secret = secret.client_secret,
    redirect_uri = redirect_uri,
    grant_type = "authorization_code",
  })
  if not data.refresh_token then
    error("Google returned no refresh token; revoke tuba at " ..
      "https://myaccount.google.com/permissions and run `tuba auth` again.", 0)
  end
  return with_expiry(data)
end

function M.refresh(secret, tok)
  local ok, data = pcall(token_request, secret, {
    client_id = secret.client_id,
    client_secret = secret.client_secret,
    refresh_token = tok.refresh_token,
    grant_type = "refresh_token",
  })
  if not ok then
    error(tostring(data) .. ". Run `tuba auth` again.", 0)
  end
  return with_expiry(data, tok)
end

-- valid bearer token, refreshing and re-saving when within 60s of expiry
function M.access_token()
  local tok = M.load_token()
  if not tok then error(NOT_AUTHORIZED, 0) end
  if tok.access_token and tok.expires_at and tok.expires_at - 60 > M.NOW() then
    return tok.access_token
  end
  tok = M.refresh(M.load_secret(), tok)
  M.save_token(tok)
  return tok.access_token
end

-- "GET /?state=x&code=y HTTP/1.1" -> query table
function M.parse_callback(request_line)
  local path = (request_line or ""):match("^%u+%s+(%S+)")
  if not path then return nil, "malformed request" end
  local qs = path:match("%?(.*)$") or ""
  return http.decode_query(qs)
end

local function random_state()
  local t = {}
  for i = 1, 16 do t[i] = string.format("%02x", math.random(0, 255)) end
  return table.concat(t)
end

local function respond(client, status, text)
  local body = "<!doctype html><meta charset=utf-8><title>tuba</title>" ..
    "<p style='font:16px sans-serif;margin:3em'>" .. text .. "</p>"
  client:send(("HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\n" ..
    "Content-Length: %d\r\nConnection: close\r\n\r\n%s"):format(status, #body, body))
end

-- Interactive login. opts.announce(url) is called once the listener is up
-- (defaults to opening a browser). Blocks until the redirect arrives or
-- opts.timeout seconds pass. Returns the saved token table.
function M.login(opts)
  opts = opts or {}
  M.prepare_profile()
  local secret = M.load_secret()
  local server = assert(socket.bind("127.0.0.1", 0))
  local _, port = server:getsockname()
  local redirect_uri = "http://127.0.0.1:" .. port
  math.randomseed(M.NOW() + port)
  local state = random_state()
  local url = M.auth_url(secret, redirect_uri, state)

  local announce = opts.announce or function(u)
    io.stderr:write("Authorize tuba in your browser:\n" .. u .. "\n")
    M.OPEN_BROWSER(u)
  end
  announce(url)

  server:settimeout(opts.timeout or M.LOGIN_TIMEOUT)
  local client, err = server:accept()
  if not client then
    server:close()
    error("No authorization callback received (" .. tostring(err) .. ")", 0)
  end
  client:settimeout(10)
  local line = client:receive("*l")
  local q = M.parse_callback(line) or {}
  local ok, tok = false, nil
  if q.error then
    tok = "Authorization refused: " .. q.error
  elseif q.state ~= state then
    tok = "State mismatch in callback; refusing code"
  elseif not q.code or q.code == "" then
    tok = "Callback carried no authorization code"
  else
    ok, tok = pcall(M.exchange, secret, q.code, redirect_uri)
  end
  respond(client, ok and "200 OK" or "400 Bad Request",
    ok and "tuba is authorized. You can close this tab." or ("tuba: " .. tostring(tok)))
  client:close()
  server:close()
  if not ok then error(tostring(tok), 0) end
  M.save_token(tok)
  return tok
end

function M.status()
  local tok = M.load_token()
  if not tok then
    return { authorized = false, profile = config.profile(), dir = config.dir(),
      token_path = config.token_path(), hint = NOT_AUTHORIZED }
  end
  return {
    authorized = true,
    profile = config.profile(),
    dir = config.dir(),
    token_path = config.token_path(),
    scope = tok.scope,
    access_token_expires_in = tok.expires_at and (tok.expires_at - M.NOW()) or nil,
  }
end

return M
