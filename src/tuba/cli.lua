-- Terminal front end over the same tools the MCP server exposes.
local json = require("dkjson")
local tuba = require("tuba")

local M = {}

M.USAGE = [[
usage: tuba [serve]                  MCP server on stdio (default)
       tuba auth [--profile name]    authorize with Google in a browser
       tuba tools                    list tools and their arguments
       tuba <tool> [--key value]...  call a tool

  booleans: --key true|false     arrays: --key a,b,c     dashes become underscores
  --profile name   which channel: ~/.config/tuba/<name>/ holds client_secret.json,
                   youtube.token.json and defaults.json (default $TUBA_PROFILE or "default";
                   $TUBA_DIR names a profile directory outright)
]]

local function coerce(schema, raw)
  local t = schema and schema.type
  if t == "boolean" then
    if raw == "true" then return true end
    if raw == "false" then return false end
    error("expected true or false, got " .. raw, 0)
  elseif t == "integer" or t == "number" then
    return tonumber(raw) or error("expected a number, got " .. raw, 0)
  elseif t == "array" then
    local out = {}
    for item in raw:gmatch("[^,]+") do
      out[#out + 1] = coerce(schema.items, (item:gsub("^%s+", ""):gsub("%s+$", "")))
    end
    return out
  end
  return raw
end

-- { "--title", "x", "--dry-run", "true" } -> { title = "x", dry_run = true }
function M.parse(props, argv, start)
  local args = {}
  local i = start or 1
  while i <= #argv do
    local key = argv[i]:match("^%-%-(.+)$")
    if not key then error("unexpected argument: " .. argv[i], 0) end
    key = key:gsub("%-", "_")
    local schema = props[key]
    if not schema then error("unknown option --" .. argv[i]:sub(3), 0) end
    local raw = argv[i + 1]
    if raw == nil then error("--" .. key .. " needs a value", 0) end
    args[key] = coerce(schema, raw)
    i = i + 2
  end
  return args
end

local function list_tools(srv)
  local out = {}
  for _, name in ipairs(srv.registry.tool_order) do
    local t = srv.registry.tools[name]
    out[#out + 1] = name .. "  " .. t.description
    local props = t.input.properties
    local keys = {}
    for k in pairs(props) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local p = props[k]
      out[#out + 1] = ("    --%-26s %-8s %s"):format(k:gsub("_", "-"),
        p.type == "array" and "array" or p.type, p.description or "")
    end
    out[#out + 1] = ""
  end
  return table.concat(out, "\n")
end

-- returns exit code; output goes to `out` (stdout) and `err` (stderr) writers
function M.run(argv, out, err)
  local srv = tuba.server()
  local cmd = argv[1] or "serve"
  if cmd == "serve" then
    srv:run()
    return 0
  elseif cmd == "auth" then
    local config = require("tuba.config")
    local ok, res = pcall(function()
      local opts = M.parse({ profile = { type = "string" } }, argv, 2)
      if opts.profile and not config.valid_profile(opts.profile) then
        error("profile must be a plain name such as main", 0)
      end
      config.current = opts.profile
      require("tuba.auth").login()
      return require("tuba.youtube").my_channel()
    end)
    local profile = config.profile()
    config.current = nil
    if not ok then err(tostring(res) .. "\n") return 1 end
    out(("Authorized %s as %s (%s)\n"):format(profile, tostring(res.title), tostring(res.id)))
    return 0
  elseif cmd == "tools" then
    out(list_tools(srv))
    return 0
  elseif cmd == "-h" or cmd == "--help" or cmd == "help" then
    out(M.USAGE)
    return 0
  end
  local tool = srv.registry.tools[cmd]
  if not tool then
    err("unknown command: " .. cmd .. "\n" .. M.USAGE)
    return 2
  end
  local ok, res = pcall(function()
    return tool.handler(M.parse(tool.input.properties, argv, 2), {})
  end)
  if not ok then err(tostring(res) .. "\n") return 1 end
  if type(res) == "string" then out(res .. "\n") else out(json.encode(res, { indent = true }) .. "\n") end
  -- a report that says ok = false (video_check) is a failed command
  if type(res) == "table" and res.ok == false then return 1 end
  return 0
end

function M.main(argv)
  local code = M.run(argv, function(s) io.stdout:write(s) end, function(s) io.stderr:write(s) end)
  os.exit(code)
end

return M
