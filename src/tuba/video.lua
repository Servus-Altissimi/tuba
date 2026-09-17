-- Turn upload arguments into the exact videos.insert request, and a video
-- resource into a flat summary. Pure: no IO beyond stat-ing the file, so the
-- result can be printed before sending.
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

function M.build(args)
  local a = {}
  for k, v in pairs(args) do a[k] = given(v) end

  if type(a.file) ~= "string" or a.file == "" then fail("file is required") end
  local size, err = config.file_size(a.file)
  if not size then fail("Cannot read file: " .. err) end
  if size == 0 then fail("file is empty: " .. a.file) end

  if type(a.title) ~= "string" or a.title == "" then fail("title is required") end
  local snippet = { title = text(a.title, "title", M.TITLE_MAX, "characters") }
  if a.description then
    snippet.description = text(a.description, "description", M.DESCRIPTION_MAX, "bytes")
  end
  if a.tags then
    if type(a.tags) ~= "table" then fail("tags must be an array of strings") end
    local tags = {}
    for i, t in ipairs(a.tags) do
      if type(t) ~= "string" or t == "" then fail("tags must be non-empty strings") end
      tags[i] = t
    end
    if #tags > 0 then
      local n = M.tags_length(tags)
      if n > M.TAGS_MAX then
        fail(("tags total %d characters (commas and quoted spaces count); " ..
          "YouTube allows at most %d"):format(n, M.TAGS_MAX))
      end
      snippet.tags = youtube.array(tags)
    end
  end
  if a.category_id then
    local id = tostring(a.category_id)
    if not id:match("^%d+$") then fail("category_id must be numeric; see the video_categories tool") end
    snippet.categoryId = id
  end
  if a.language then
    if type(a.language) ~= "string" then fail("language must be a BCP-47 code such as en or pt-BR") end
    snippet.defaultLanguage = a.language
    snippet.defaultAudioLanguage = a.language
  end
  if a.audio_language then
    if type(a.audio_language) ~= "string" then fail("audio_language must be a BCP-47 code") end
    snippet.defaultAudioLanguage = a.audio_language
  end

  if not a.privacy then fail("privacy is required: public, unlisted or private") end
  local status = { privacyStatus = one_of(M.PRIVACY, a.privacy, "privacy") }
  if a.publish_at then
    if status.privacyStatus ~= "private" then
      fail("publish_at requires privacy = private; YouTube makes the video public at that time")
    end
    status.publishAt = timestamp(a.publish_at, "publish_at")
  end
  if a.license then status.license = one_of(M.LICENSE, a.license, "license") end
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

  local body = { snippet = snippet, status = status }
  local parts = { "snippet", "status" }
  if a.recording_date then
    body.recordingDetails = { recordingDate = timestamp(a.recording_date, "recording_date") }
    parts[#parts + 1] = "recordingDetails"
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
