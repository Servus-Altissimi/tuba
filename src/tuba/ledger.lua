-- The profile's record of what tuba sent: one JSON line per call that cost
-- quota or changed something, in <profile>/ledger.jsonl. Writes carry the
-- id, title and a hash of the arguments; everything carries its quota units,
-- which is what the daily quota is summed from. YouTube's quota day is
-- midnight Pacific time, so the day arithmetic here is Pacific.
local json = require("dkjson")
local config = require("tuba.config")

local M = {}

M.BUDGET = 10000
M.NOW = os.time

-- days since 1970-01-01 from a civil date and back (Howard Hinnant's algorithms)
function M.days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = (y >= 0 and y or y - 399) // 400
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = (153 * mp + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end

function M.civil_from_days(z)
  z = z + 719468
  local era = (z >= 0 and z or z - 146096) // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return (m <= 2 and y + 1 or y), m, d
end

local function nth_sunday(y, m, n)
  local first = M.days_from_civil(y, m, 1)
  local wday = (first + 4) % 7 -- 0 = Sunday
  return 1 + (7 - wday) % 7 + (n - 1) * 7
end

-- seconds to add to UTC for Pacific time at instant t: PDT from the second
-- Sunday of March 02:00 to the first Sunday of November 02:00, else PST
function M.pacific_offset(t)
  local y = M.civil_from_days(t // 86400)
  local start = M.days_from_civil(y, 3, nth_sunday(y, 3, 2)) * 86400 + 10 * 3600
  local stop = M.days_from_civil(y, 11, nth_sunday(y, 11, 1)) * 86400 + 9 * 3600
  return (t >= start and t < stop) and -7 * 3600 or -8 * 3600
end

-- the Pacific calendar day of t as YYYY-MM-DD, with its UTC start and end
function M.pacific_day(t)
  local off = M.pacific_offset(t)
  local days = (t + off) // 86400
  local y, m, d = M.civil_from_days(days)
  local first = days * 86400 - off
  local last = (days + 1) * 86400 - M.pacific_offset((days + 1) * 86400 - off)
  return ("%04d-%02d-%02d"):format(y, m, d), first, last
end

function M.iso(t)
  return os.date("!%Y-%m-%dT%H:%M:%SZ", t)
end

function M.parse_iso(s)
  local y, mo, d, h, mi, se = (s or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
  if not y then return nil end
  return M.days_from_civil(tonumber(y), tonumber(mo), tonumber(d)) * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(se)
end

-- JSON with every object's keys sorted, so equal arguments hash equal
function M.canonical(v)
  if type(v) ~= "table" then return json.encode(v) end
  local mt = getmetatable(v)
  local is_array = (mt and mt.__jsontype == "array") or (#v > 0 and next(v, #v) == nil)
  if is_array then
    local parts = {}
    for i = 1, #v do parts[i] = M.canonical(v[i]) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  local parts = {}
  for i, k in ipairs(keys) do parts[i] = json.encode(k) .. ":" .. M.canonical(v[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

-- FNV-1a, 64 bit, as 16 hex digits
function M.fnv1a(s)
  local h = 0xcbf29ce484222325
  for i = 1, #s do
    h = h ~ s:byte(i)
    h = h * 0x100000001b3
  end
  return ("%016x"):format(h)
end

function M.append(entry)
  local path = config.ledger_path()
  local dir = config.dir()
  if not config.is_dir(dir) and not config.mkdir(dir) then return nil, "Cannot create " .. dir end
  entry.time = entry.time or M.iso(M.NOW())
  return config.append_file(path, json.encode(entry, { keyorder = {
    "time", "profile", "tool", "kind", "quota_units", "id", "title", "body_hash" } }) .. "\n")
end

-- entries in file order; since is YYYY-MM-DD or an ISO time
function M.read(opts)
  opts = opts or {}
  local raw = config.read_file(config.ledger_path())
  local out = {}
  if not raw then return out end
  local since = opts.since
  if since and since:match("^%d%d%d%d%-%d%d%-%d%d$") then since = since .. "T00:00:00Z" end
  for line in raw:gmatch("[^\n]+") do
    local e = json.decode(line)
    if type(e) == "table" and (not since or (e.time or "") >= since)
        and (opts.all or e.kind == "write") then
      out[#out + 1] = e
    end
  end
  return out
end

-- today's Pacific quota day summed from the ledger
function M.quota(now)
  now = now or M.NOW()
  local day, first, last = M.pacific_day(now)
  local used, by_tool, calls = 0, {}, 0
  for _, e in ipairs(M.read({ all = true })) do
    local t = M.parse_iso(e.time)
    local units = tonumber(e.quota_units) or 0
    if t and t >= first and t < last and units > 0 then
      used = used + units
      calls = calls + 1
      by_tool[e.tool or "?"] = (by_tool[e.tool or "?"] or 0) + units
    end
  end
  return {
    profile = config.profile(),
    day = day,
    used = used,
    budget = M.BUDGET,
    remaining = M.BUDGET - used,
    calls = calls,
    by_tool = setmetatable(by_tool, { __jsontype = "object" }),
    resets_at = M.iso(last),
    note = "Counts what this tuba profile sent since the ledger began; other clients of the same Google project are not in it.",
  }
end

return M
