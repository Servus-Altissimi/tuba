-- Video metadata: the exact videos.insert request from upload arguments, the
-- merged videos.update body from a fetched video plus the fields given, and
-- the flat summary of a video resource. Pure apart from stat-ing files, so
-- every result can be printed before anything is sent.
local json = require("dkjson")
local config = require("tuba.config")
local youtube = require("tuba.youtube")

local M = {}

M.PRIVACY = { "public", "unlisted", "private" }
M.LICENSE = { "youtube", "creativeCommon" }
M.TITLE_MAX = 100
M.DESCRIPTION_MAX = 5000
M.TAGS_MAX = 500

local function given(v)
  if v == nil or v == json.null then return nil end
  return v
end

local function fail(msg) error(msg, 0) end

local function chars(s)
  return utf8.len(s) or #s
end

local function one_of(list, v, name)
  for _, x in ipairs(list) do
    if x == v then return v end
  end
  fail(name .. " must be one of: " .. table.concat(list, ", "))
end

local function bool(v, name)
  if type(v) ~= "boolean" then fail(name .. " must be true or false") end
  return v
end

local function timestamp(v, name)
  if type(v) ~= "string" or not v:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d")
      or not (v:match("Z$") or v:match("[+-]%d%d:%d%d$")) then
    fail(name .. " must be an RFC 3339 timestamp, e.g. 2026-10-01T12:00:00Z")
  end
  return v
end

-- YouTube's rule: commas between tags count, and a tag containing a space
-- counts as if wrapped in quotes.
function M.tags_length(tags)
  local n = 0
  for i, t in ipairs(tags) do
    n = n + chars(t) + (t:find(" ", 1, true) and 2 or 0) + (i > 1 and 1 or 0)
  end
  return n
end

local function text(v, name, max, unit)
  if type(v) ~= "string" then fail(name .. " must be a string") end
  if v:find("[<>]") then fail(name .. " may not contain < or >") end
  local len = unit == "bytes" and #v or chars(v)
  if len > max then
    fail(("%s is %d %s; YouTube allows at most %d"):format(name, len, unit, max))
  end
  return v
end

local function tag_list(v)
  if type(v) ~= "table" then fail("tags must be an array of strings") end
  local tags = {}
  for i, t in ipairs(v) do
    if type(t) ~= "string" or t == "" then fail("tags must be non-empty strings") end
    tags[i] = t
  end
  local n = M.tags_length(tags)
  if n > M.TAGS_MAX then
    fail(("tags total %d characters (commas and quoted spaces count); " ..
      "YouTube allows at most %d"):format(n, M.TAGS_MAX))
  end
  return youtube.array(tags)
end

-- one localized title/description, validated like the originals
function M.localization(lang, loc)
  if type(lang) ~= "string" or not lang:match("^%a%a%a?[%w%-]*$") then
    fail("localization language must be a BCP-47 code such as de or pt-BR, got " .. tostring(lang))
  end
  if type(loc) ~= "table" then fail("localization " .. lang .. " must be an object with title and description") end
  local out = {}
  if given(loc.title) ~= nil then out.title = text(loc.title, lang .. " title", M.TITLE_MAX, "characters") end
  if given(loc.description) ~= nil then
    out.description = text(loc.description, lang .. " description", M.DESCRIPTION_MAX, "bytes")
  end
  if out.title == nil and out.description == nil then fail("localization " .. lang .. " has neither title nor description") end
  return out
end

-- { lang = { title, description } } validated, as an object
function M.localizations(t)
  if type(t) ~= "table" then fail("localizations must be an object keyed by language") end
  local out, n = {}, 0
  for lang, loc in pairs(t) do
    out[lang] = M.localization(lang, loc)
    n = n + 1
  end
  if n == 0 then fail("localizations is empty") end
  return youtube.object(out)
end

-- strip nil and JSON null so "not given" is one thing
function M.given(args)
  local a = {}
  for k, v in pairs(args) do a[k] = given(v) end
  return a
end

-- Write the metadata fields present in `a` onto body.snippet, body.status and
-- body.recordingDetails, validated. Fields not in `a` are left untouched, so
-- the same code serves insert (empty body) and update (fetched body).
function M.apply(a, body)
  local snippet, status = body.snippet, body.status
  if a.title ~= nil then snippet.title = text(a.title, "title", M.TITLE_MAX, "characters") end
  if a.description ~= nil then
    snippet.description = text(a.description, "description", M.DESCRIPTION_MAX, "bytes")
  end
  if a.tags ~= nil then snippet.tags = tag_list(a.tags) end
  if a.category_id ~= nil then
    local id = tostring(a.category_id)
    if not id:match("^%d+$") then fail("category_id must be numeric; see the video_categories tool") end
    snippet.categoryId = id
  end
  if a.language ~= nil then
    if type(a.language) ~= "string" then fail("language must be a BCP-47 code such as en or pt-BR") end
    snippet.defaultLanguage = a.language
  end
  if a.audio_language ~= nil then
    if type(a.audio_language) ~= "string" then fail("audio_language must be a BCP-47 code") end
    snippet.defaultAudioLanguage = a.audio_language
  end

  if a.privacy ~= nil then
    status.privacyStatus = one_of(M.PRIVACY, a.privacy, "privacy")
    -- only a private video can carry a schedule
    if a.privacy ~= "private" then status.publishAt = nil end
  end
  if a.publish_at ~= nil then
    if status.privacyStatus ~= "private" then
      fail("publish_at requires privacy = private; YouTube makes the video public at that time")
    end
    status.publishAt = timestamp(a.publish_at, "publish_at")
  end
  if a.license ~= nil then status.license = one_of(M.LICENSE, a.license, "license") end
  if a.embeddable ~= nil then status.embeddable = bool(a.embeddable, "embeddable") end
  if a.public_stats_viewable ~= nil then
    status.publicStatsViewable = bool(a.public_stats_viewable, "public_stats_viewable")
  end
  if a.made_for_kids ~= nil then
    status.selfDeclaredMadeForKids = bool(a.made_for_kids, "made_for_kids")
  end
  if a.contains_synthetic_media ~= nil then
    status.containsSyntheticMedia = bool(a.contains_synthetic_media, "contains_synthetic_media")
  end

  if a.recording_date ~= nil then
    body.recordingDetails = body.recordingDetails or {}
    body.recordingDetails.recordingDate = timestamp(a.recording_date, "recording_date")
  end
  return body
end

function M.build(args)
  local a = M.given(args)

  if type(a.file) ~= "string" or a.file == "" then fail("file is required") end
  local size, err = config.file_size(a.file)
  if not size then fail("Cannot read file: " .. err) end
  if size == 0 then fail("file is empty: " .. a.file) end
  if type(a.title) ~= "string" or a.title == "" then fail("title is required") end
  if not a.privacy then fail("privacy is required: public, unlisted or private") end

  local body = M.apply(a, { snippet = {}, status = {} })
  local snippet = body.snippet
  if snippet.tags and #snippet.tags == 0 then snippet.tags = nil end
  if a.language and not a.audio_language then snippet.defaultAudioLanguage = a.language end

  local parts = { "snippet", "status" }
  if body.recordingDetails then parts[#parts + 1] = "recordingDetails" end
  if a.localizations ~= nil then
    if not snippet.defaultLanguage then fail("localizations need language (the video's default language)") end
    body.localizations = M.localizations(a.localizations)
    parts[#parts + 1] = "localizations"
  end

  local params = { part = table.concat(parts, ",") }
  if a.notify_subscribers ~= nil then
    params.notifySubscribers = tostring(bool(a.notify_subscribers, "notify_subscribers"))
  end
  if a.auto_levels ~= nil then params.autoLevels = tostring(bool(a.auto_levels, "auto_levels")) end
  if a.stabilize ~= nil then params.stabilize = tostring(bool(a.stabilize, "stabilize")) end

  local thumbnail
  if a.thumbnail then
    if type(a.thumbnail) ~= "string" then fail("thumbnail must be a file path") end
    if not config.file_size(a.thumbnail) then fail("Cannot read thumbnail " .. a.thumbnail) end
    thumbnail = a.thumbnail
  end
  local playlist_id
  if a.playlist_id then
    if type(a.playlist_id) ~= "string" or a.playlist_id == "" then fail("playlist_id must be a string") end
    playlist_id = a.playlist_id
  end

  return {
    file = a.file,
    size = size,
    body = body,
    params = params,
    thumbnail = thumbnail,
    playlist_id = playlist_id,
  }
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return setmetatable(out, getmetatable(v))
end

local PARTS = {
  snippet = { "title", "description", "tags", "category_id", "language", "audio_language" },
  status = { "privacy", "publish_at", "license", "embeddable", "public_stats_viewable", "made_for_kids",
    "contains_synthetic_media" },
  recordingDetails = { "recording_date" },
}

-- the parts of a video that the given fields belong to
function M.parts(a)
  local out = {}
  for _, part in ipairs({ "snippet", "status", "recordingDetails" }) do
    for _, field in ipairs(PARTS[part]) do
      if a[field] ~= nil then out[#out + 1] = part break end
    end
  end
  return out
end

-- a fetched video's parts, copied whole, with the given fields written over them
function M.merge(item, args)
  local a = M.given(args)
  local body = {
    id = item.id,
    snippet = copy(item.snippet) or {},
    status = copy(item.status) or {},
    recordingDetails = copy(item.recordingDetails),
  }
  return M.apply(a, body)
end

local function same(x, y)
  if type(x) == "table" and type(y) == "table" then return json.encode(x) == json.encode(y) end
  return x == y
end

-- [{ field = "snippet.title", from = old, to = new }, ...] over the fields
-- that differ between two update bodies; from/to absent means the field
-- was absent on that side.
function M.diff(before, after)
  local out = {}
  for _, part in ipairs({ "snippet", "status", "recordingDetails" }) do
    local keys, seen = {}, {}
    for k in pairs(before[part] or {}) do seen[k] = true keys[#keys + 1] = k end
    for k in pairs(after[part] or {}) do
      if not seen[k] then keys[#keys + 1] = k end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local x = before[part] and before[part][k]
      local y = after[part] and after[part][k]
      if not same(x, y) then
        out[#out + 1] = { field = part .. "." .. k, from = x, to = y }
      end
    end
  end
  return youtube.array(out)
end

-- one flat table per video resource, keyed like the tool arguments
function M.summary(v)
  local sn, st, stats, cd = v.snippet or {}, v.status or {}, v.statistics or {}, v.contentDetails or {}
  return {
    id = v.id,
    url = v.id and ("https://youtu.be/" .. v.id) or nil,
    published_at = sn.publishedAt,
    title = sn.title,
    description = sn.description,
    tags = sn.tags and youtube.array(sn.tags) or nil,
    category_id = sn.categoryId,
    language = sn.defaultLanguage,
    audio_language = sn.defaultAudioLanguage,
    privacy = st.privacyStatus,
    publish_at = st.publishAt,
    upload_status = st.uploadStatus,
    license = st.license,
    embeddable = st.embeddable,
    public_stats_viewable = st.publicStatsViewable,
    made_for_kids = st.selfDeclaredMadeForKids,
    contains_synthetic_media = st.containsSyntheticMedia,
    views = tonumber(stats.viewCount),
    likes = tonumber(stats.likeCount),
    comments = tonumber(stats.commentCount),
    duration = cd.duration,
    definition = cd.definition,
    recording_date = v.recordingDetails and v.recordingDetails.recordingDate,
  }
end

return M
