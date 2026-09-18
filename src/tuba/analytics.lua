-- YouTube Analytics API v2 queries for the authorized channel. Every result
-- is { columns, rows, note }: column names, rows as arrays, and the note that
-- days are Pacific time and the data lags.
local youtube = require("tuba.youtube")

local M = {}

M.NOTE = "Days are Pacific time; data lags 2 to 3 days."
M.NOW = os.time

-- traffic source types the API can break down by insightTrafficSourceDetail;
-- SHORTS is not one of them
M.DETAIL_SOURCES = {
  "ADVERTISING", "CAMPAIGN_CARD", "END_SCREEN", "EXT_URL", "HASHTAGS", "NOTIFICATION",
  "RELATED_VIDEO", "SOUND_PAGE", "SUBSCRIBER", "VIDEO_REMIXES", "YT_CHANNEL", "YT_OTHER_PAGE", "YT_SEARCH",
}

local function fail(msg) error(msg, 0) end

function M.date(v, name)
  if type(v) ~= "string" or not v:match("^%d%d%d%d%-%d%d%-%d%d$") then
    fail(name .. " must be a date as YYYY-MM-DD")
  end
  return v
end

-- YYYY-MM-DD of today (UTC) and of `days` days earlier
function M.window(days)
  if type(days) ~= "number" or days < 1 or days ~= math.floor(days) then
    fail("days must be a whole number of at least 1")
  end
  local now = M.NOW()
  local last = os.date("!%Y-%m-%d", now)
  local first = os.date("!%Y-%m-%d", now - (days - 1) * 86400)
  return first, last
end

-- one query; q keys are the tool argument names
function M.report(q)
  local query = {
    ids = "channel==MINE",
    startDate = M.date(q.start_date, "start_date"),
    endDate = M.date(q.end_date, "end_date"),
    metrics = q.metrics,
    dimensions = q.dimensions,
    filters = q.filters,
    sort = q.sort,
    maxResults = q.max_results,
  }
  local data = youtube.call("GET", youtube.ANALYTICS .. "/reports", query)
  local columns = {}
  for i, h in ipairs(data.columnHeaders or {}) do columns[i] = h.name end
  return { columns = youtube.array(columns), rows = youtube.array(data.rows or {}), note = M.NOTE }
end

function M.column(result, name)
  for i, c in ipairs(result.columns) do
    if c == name then return i end
  end
  return nil
end

-- append `name` = rows[num] / rows[den] (4 decimals; null when den is 0)
function M.ratio(result, name, num, den)
  local n, d = M.column(result, num), M.column(result, den)
  if not n or not d then return result end
  result.columns[#result.columns + 1] = name
  for _, row in ipairs(result.rows) do
    local x, y = tonumber(row[n]), tonumber(row[d])
    if x and y and y > 0 then
      row[#row + 1] = math.floor(x / y * 10000 + 0.5) / 10000
    else
      row[#row + 1] = require("dkjson").null
    end
  end
  return result
end

function M.sum(result, name)
  local i = M.column(result, name)
  if not i then return nil end
  local total = 0
  for _, row in ipairs(result.rows) do total = total + (tonumber(row[i]) or 0) end
  return total
end

local function video_filter(video_id)
  return video_id and ("video==" .. video_id) or nil
end

function M.videos(q)
  return M.ratio(M.report{
    start_date = q.start_date, end_date = q.end_date,
    dimensions = "video", metrics = "views,engagedViews,averageViewPercentage,averageViewDuration,likes",
    sort = "-views", filters = video_filter(q.video_id), max_results = q.max_results,
  }, "stayed_ratio", "engagedViews", "views")
end

function M.daily(q)
  return M.ratio(M.report{
    start_date = q.start_date, end_date = q.end_date,
    dimensions = "day", metrics = "views,engagedViews,estimatedMinutesWatched,subscribersGained",
    filters = video_filter(q.video_id),
  }, "stayed_ratio", "engagedViews", "views")
end

function M.traffic(q)
  if q.source then
    local ok = false
    for _, s in ipairs(M.DETAIL_SOURCES) do ok = ok or s == q.source end
    if not ok then
      fail("source must be one of " .. table.concat(M.DETAIL_SOURCES, ", ") ..
        "; the API has no detail for SHORTS")
    end
    local filters = "insightTrafficSourceType==" .. q.source
    if q.video_id then filters = filters .. ";video==" .. q.video_id end
    return M.report{
      start_date = q.start_date, end_date = q.end_date,
      dimensions = "insightTrafficSourceDetail", metrics = "views,engagedViews",
      filters = filters, sort = "-views", max_results = 25,
    }
  end
  return M.report{
    start_date = q.start_date, end_date = q.end_date,
    dimensions = "insightTrafficSourceType", metrics = "views,engagedViews",
    filters = video_filter(q.video_id),
  }
end

function M.retention(q)
  return M.report{
    start_date = q.start_date, end_date = q.end_date,
    dimensions = "elapsedVideoTimeRatio", metrics = "audienceWatchRatio",
    filters = video_filter(q.video_id),
  }
end

-- The 24 h verdict: one video, the last `days` days, per-day rows plus
-- totals and the share of its views the Shorts feed sent.
function M.shorts(video_id, days)
  local first, last = M.window(days)
  local daily = M.ratio(M.report{
    start_date = first, end_date = last, dimensions = "day",
    metrics = "views,engagedViews,averageViewPercentage,averageViewDuration,likes,shares,comments",
    filters = video_filter(video_id), sort = "day",
  }, "stayed_ratio", "engagedViews", "views")
  local traffic = M.report{
    start_date = first, end_date = last, dimensions = "insightTrafficSourceType",
    metrics = "views", filters = video_filter(video_id),
  }
  local by_source, total = {}, 0
  for _, row in ipairs(traffic.rows) do
    by_source[row[1]] = tonumber(row[2]) or 0
    total = total + (tonumber(row[2]) or 0)
  end
  local views, engaged = M.sum(daily, "views") or 0, M.sum(daily, "engagedViews") or 0
  return {
    video_id = video_id,
    start_date = first,
    end_date = last,
    columns = daily.columns,
    rows = daily.rows,
    totals = {
      views = views,
      engagedViews = engaged,
      stayed_ratio = views > 0 and math.floor(engaged / views * 10000 + 0.5) / 10000 or require("dkjson").null,
      likes = M.sum(daily, "likes"),
      shares = M.sum(daily, "shares"),
      comments = M.sum(daily, "comments"),
    },
    traffic = youtube.object(by_source),
    shorts_share = total > 0 and math.floor((by_source.SHORTS or 0) / total * 10000 + 0.5) / 10000 or require("dkjson").null,
    note = M.NOTE,
  }
end

return M
