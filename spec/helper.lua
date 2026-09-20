local json = require("dkjson")
local http = require("tuba.http")
local config = require("tuba.config")

local H = {}

-- feed one message table, return array of decoded out-messages
function H.rpc(session, msg)
  local outs = session:feed(json.encode(msg))
  local decoded = {}
  for i, line in ipairs(outs) do decoded[i] = json.decode(line) end
  return decoded
end

function H.init(session)
  local r = H.rpc(session, {
    jsonrpc = "2.0", id = 1, method = "initialize",
    params = {
      protocolVersion = "2025-06-18",
      capabilities = setmetatable({}, { __jsontype = "object" }),
      clientInfo = { name = "test", version = "0" },
    },
  })
  H.rpc(session, { jsonrpc = "2.0", method = "notifications/initialized" })
  return r[1].result
end

-- response, decoded result (its quota_units lifted out), quota units
function H.call(session, id, name, args)
  local r = H.rpc(session, { jsonrpc = "2.0", id = id, method = "tools/call",
    params = { name = name, arguments = args } })[1]
  local text = r.result and r.result.content[1].text
  local out = text and json.decode(text) or text
  local units
  if type(out) == "table" then
    units = out.quota_units
    out.quota_units = nil
  end
  return r, out, units
end

function H.tmpfile(content, suffix)
  local base = os.tmpname()
  if suffix then os.remove(base) end
  local path = base .. (suffix or "")
  local f = assert(io.open(path, "wb"))
  f:write(content or "")
  f:close()
  return path
end

function H.tmpdir()
  local d = os.tmpname()
  os.remove(d)
  assert(os.execute("mkdir -p '" .. d .. "'"))
  return d
end

-- Replace http.request with a scripted fake. `script` is a list of
-- responses or functions(req) -> response. Returns the recorded requests.
function H.fake_http(script)
  local calls, n = {}, 0
  http.request = function(req)
    n = n + 1
    local rec = { method = req.method, url = req.url, headers = req.headers, body = req.body }
    if req.source then
      local parts = {}
      while true do
        local chunk = req.source()
        if not chunk then break end
        parts[#parts + 1] = chunk
      end
      rec.body = table.concat(parts)
    end
    calls[#calls + 1] = rec
    local step = script[n]
    if step == nil then error("unexpected http call #" .. n .. " " .. req.method .. " " .. req.url) end
    if type(step) == "function" then return step(rec) end
    if step.err then return nil, step.err end
    return step
  end
  return calls
end

function H.json_response(status, body, headers)
  return { status = status, headers = headers or {}, body = json.encode(body) }
end

function H.use_dir(dir)
  config.dir = function() return dir end
end

-- { method, url (no query), query (decoded), body (decoded JSON) } of a recorded call
function H.shape(rec)
  local url, qs = rec.url:match("^([^?]*)%??(.*)$")
  local body = rec.body and json.decode(rec.body)
  return { method = rec.method, url = url, query = http.decode_query(qs), body = body or nil }
end

-- Inside a describe, given its before_each and after_each: a fresh MCP
-- session per test with a fake bearer token. Returns
-- call(name, args) -> response, decoded result.
function H.tools(before_each, after_each)
  local auth = require("tuba.auth")
  local e, real_token, real_request, real_dir, dir
  before_each(function()
    real_token, real_request, real_dir = auth.access_token, http.request, config.dir
    auth.access_token = function() return "tok" end
    dir = H.tmpdir()
    H.use_dir(dir)
    e = require("tuba").server():engine()
    H.init(e)
  end)
  after_each(function()
    auth.access_token, http.request, config.dir = real_token, real_request, real_dir
    os.execute("rm -rf '" .. dir .. "'")
  end)
  local n = 100
  return function(name, args)
    n = n + 1
    return H.call(e, n, name, args or setmetatable({}, { __jsontype = "object" }))
  end
end

return H
