-- One HTTPS call. Everything network-shaped goes through M.request so tests
-- can swap it for a fake.
local https = require("ssl.https")
local http = require("socket.http")
local ltn12 = require("ltn12")

local M = {}

M.TIMEOUT = tonumber(os.getenv("TUBA_HTTP_TIMEOUT")) or 120
M.USER_AGENT = "tuba/" .. require("tuba.config").VERSION

local CA_FILES = {
  "/etc/ssl/certs/ca-certificates.crt",
  "/etc/ssl/cert.pem",
  "/etc/pki/tls/certs/ca-bundle.crt",
  "/usr/local/etc/openssl/cert.pem",
}

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local cafile
function M.cafile()
  if cafile == nil then
    cafile = os.getenv("SSL_CERT_FILE")
    if not cafile or cafile == "" then
      cafile = false
      for _, p in ipairs(CA_FILES) do
        if exists(p) then cafile = p break end
      end
    end
  end
  return cafile or nil
end

-- req: { method?, url, headers?, body? (string) | source? (ltn12 source) }
-- returns { status, headers, body } or nil, err
function M.request(req)
  https.TIMEOUT = M.TIMEOUT
  http.TIMEOUT = M.TIMEOUT
  local headers = { ["user-agent"] = M.USER_AGENT }
  for k, v in pairs(req.headers or {}) do headers[k:lower()] = tostring(v) end
  local source = req.source
  if req.body then
    source = ltn12.source.string(req.body)
    headers["content-length"] = tostring(#req.body)
  elseif not source and req.method and req.method ~= "GET" then
    headers["content-length"] = "0"
  end
  local chunks = {}
  local ok, status, rheaders = https.request{
    url = req.url,
    method = req.method or "GET",
    headers = headers,
    source = source,
    sink = ltn12.sink.table(chunks),
    verify = "peer",
    cafile = M.cafile(),
    capath = os.getenv("SSL_CERT_DIR"),
  }
  if not ok then return nil, tostring(status) end
  return { status = status, headers = rheaders or {}, body = table.concat(chunks) }
end

function M.encode_query(params)
  local keys = {}
  for k, v in pairs(params) do
    if v ~= nil then keys[#keys + 1] = k end
  end
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = M.escape(k) .. "=" .. M.escape(tostring(params[k]))
  end
  return table.concat(parts, "&")
end

function M.escape(s)
  return (tostring(s):gsub("[^%w%-%._~]", function(c)
    return string.format("%%%02X", c:byte())
  end))
end

function M.unescape(s)
  return (s:gsub("%+", " "):gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

function M.decode_query(qs)
  local out = {}
  for pair in (qs or ""):gmatch("[^&]+") do
    local k, v = pair:match("^([^=]*)=?(.*)$")
    out[M.unescape(k)] = M.unescape(v)
  end
  return out
end

return M
