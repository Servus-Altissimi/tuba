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

function H.call(session, id, name, args)
  local r = H.rpc(session, { jsonrpc = "2.0", id = id, method = "tools/call",
    params = { name = name, arguments = args } })[1]
  local text = r.result and r.result.content[1].text
  return r, text and json.decode(text) or text
end

function H.tmpfile(content, suffix)
  local path = os.tmpname() .. (suffix or "")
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

return H
