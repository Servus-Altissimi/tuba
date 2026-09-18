-- Upload defaults per profile: defaults.json in the profile directory.
-- upload_video merges them under the arguments it was given, so a channel
-- whose every video is a synthetic voice can carry
-- contains_synthetic_media = true and never go up unlabelled.
local json = require("dkjson")
local config = require("tuba.config")

local M = {}

-- key -> JSON type; hashtags_tail is text appended to the description
M.KEYS = {
  category_id = "string",
  language = "string",
  contains_synthetic_media = "boolean",
  made_for_kids = "boolean",
  license = "string",
  embeddable = "boolean",
  notify_subscribers = "boolean",
  playlist_id = "string",
  hashtags_tail = "string",
}
M.ORDER = {
  "category_id", "language", "contains_synthetic_media", "made_for_kids", "license",
  "embeddable", "notify_subscribers", "playlist_id", "hashtags_tail",
}

local function fail(msg) error(msg, 0) end

local function given(v)
  if v == nil or v == json.null then return nil end
  return v
end

function M.load()
  local path = config.defaults_path()
  local raw = config.read_file(path)
  if not raw then return {} end
  local t = json.decode(raw)
  if type(t) ~= "table" then fail("Unreadable defaults file: " .. path) end
  for k, v in pairs(t) do
    local want = M.KEYS[k]
    if not want then fail(("%s: unknown key %s"):format(path, tostring(k))) end
    if type(v) ~= want then fail(("%s: %s must be a %s"):format(path, k, want)) end
  end
  return t
end

function M.save(t)
  local out = {}
  for _, k in ipairs(M.ORDER) do out[k] = t[k] end
  local path = config.defaults_path()
  if not config.is_dir(config.dir()) and not config.mkdir(config.dir()) then
    fail("Cannot create " .. config.dir())
  end
  assert(config.write_file(path, json.encode(out, { indent = true, keyorder = M.ORDER }) .. "\n"))
  return path
end

-- value comes in as text (the terminal) or typed (an MCP client); "" removes
function M.set(key, value)
  local want = M.KEYS[key]
  if not want then fail("key must be one of: " .. table.concat(M.ORDER, ", ")) end
  local t = M.load()
  if value == nil or value == json.null or value == "" then
    t[key] = nil
  elseif want == "boolean" then
    if value == true or value == "true" then t[key] = true
    elseif value == false or value == "false" then t[key] = false
    else fail(key .. " must be true or false") end
  else
    t[key] = tostring(value)
  end
  M.save(t)
  return t
end

-- upload arguments with the defaults filled in under them; second result
-- is the list of keys that came from the defaults
function M.apply(args)
  local d = M.load()
  local out, from = {}, {}
  for k, v in pairs(args) do out[k] = v end
  for _, k in ipairs(M.ORDER) do
    if k ~= "hashtags_tail" and given(out[k]) == nil and d[k] ~= nil then
      out[k] = d[k]
      from[#from + 1] = k
    end
  end
  local tail = d.hashtags_tail
  if tail and tail ~= "" then
    local desc = given(out.description)
    if type(desc) ~= "string" or desc == "" then
      out.description = tail
      from[#from + 1] = "hashtags_tail"
    elseif not desc:find(tail, 1, true) then
      out.description = desc .. "\n\n" .. tail
      from[#from + 1] = "hashtags_tail"
    end
  end
  return out, from
end

return M
