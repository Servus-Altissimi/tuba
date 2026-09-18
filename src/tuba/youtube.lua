-- YouTube Data API v3 (and Analytics API v2) client: JSON calls, resumable
-- video upload, thumbnail and playlist helpers. Bodies are sent as given;
-- nothing is added.
local json = require("dkjson")
local socket = require("socket")
local http = require("tuba.http")
local auth = require("tuba.auth")
local config = require("tuba.config")

local M = {}

M.API = "https://www.googleapis.com/youtube/v3"
M.UPLOAD = "https://www.googleapis.com/upload/youtube/v3"
M.ANALYTICS = "https://youtubeanalytics.googleapis.com/v2"
M.PAGE = 50
M.RETRIES = 5
M.BLOCK = 256 * 1024
M.SLEEP = socket.sleep
M.THUMBNAIL_MAX = 2 * 1024 * 1024
M.BANNER_MAX = 6 * 1024 * 1024

local function array(t) return setmetatable(t, { __jsontype = "array" }) end
local function object(t) return setmetatable(t, { __jsontype = "object" }) end
M.array, M.object = array, object

local function decode(body)
  local v = json.decode(body or "")
  return type(v) == "table" and v or nil
end

-- "YouTube API 403 (quotaExceeded): The request cannot be completed..."
function M.api_error(res)
  local data = decode(res.body)
  local e = data and data.error
  if type(e) == "table" then
    local reason = type(e.errors) == "table" and type(e.errors[1]) == "table"
      and e.errors[1].reason or nil
    return ("YouTube API %d%s: %s"):format(res.status,
      reason and (" (" .. reason .. ")") or "", tostring(e.message))
  end
  return ("YouTube API %d: %s"):format(res.status, (res.body or ""):sub(1, 300))
end

local function bearer()
  return "Bearer " .. auth.access_token()
end

-- Data API quota units of one request, from its method and URL
M.spent = 0
function M.cost(method, url)
  if url:find(M.ANALYTICS, 1, true) == 1 then return 0 end
  if url:find(M.UPLOAD, 1, true) == 1 then
    -- the resumable session: the POST that opens it is the upload; its PUTs are free
    if url:find("/videos", #M.UPLOAD + 1, true) == #M.UPLOAD + 1 then return method == "POST" and 1600 or 0 end
    if url:find("/captions", #M.UPLOAD + 1, true) == #M.UPLOAD + 1 then return 400 end
    return 50
  end
  if url:find(M.API, 1, true) ~= 1 then return 0 end
  local path = url:sub(#M.API + 1):match("^([^?]*)")
  if method == "GET" then
    if path == "/search" then return 100 end
    if path == "/captions" then return 50 end
    return 1
  end
  return 50
end

local function request(req)
  M.spent = M.spent + M.cost(req.method or "GET", req.url)
  return http.request(req)
end

local function url_with(base, path, query)
  local qs = query and http.encode_query(query) or ""
  return base .. path .. (qs ~= "" and ("?" .. qs) or "")
end

-- path is relative to the Data API, or a full URL (the Analytics API)
function M.call(method, path, query, body)
  local res, err = request{
    method = method,
    url = url_with(path:match("^https?://") and "" or M.API, path, query),
    headers = {
      authorization = bearer(),
      ["content-type"] = body and "application/json; charset=UTF-8" or nil,
    },
    body = body and json.encode(body) or nil,
  }
  if not res then error("YouTube request failed: " .. err, 0) end
  if res.status < 200 or res.status >= 300 then error(M.api_error(res), 0) end
  return decode(res.body) or {}
end

function M.categories(region, hl)
  local data = M.call("GET", "/videoCategories", {
    part = "snippet", regionCode = region or "US", hl = hl,
  })
  local out = {}
  for _, item in ipairs(data.items or {}) do
    if item.snippet and item.snippet.assignable then
      out[#out + 1] = { id = item.id, title = item.snippet.title }
    end
  end
  return array(out)
end

function M.languages(hl)
  local data = M.call("GET", "/i18nLanguages", { part = "snippet", hl = hl })
  local out = {}
  for _, item in ipairs(data.items or {}) do
    out[#out + 1] = { code = item.id, name = item.snippet and item.snippet.name }
  end
  return array(out)
end

function M.my_channel()
  local data = M.call("GET", "/channels", {
    part = "snippet,statistics,contentDetails,status", mine = "true",
  })
  local ch = data.items and data.items[1]
  if not ch then error("No YouTube channel on this Google account", 0) end
  local st = ch.statistics or {}
  local related = ch.contentDetails and ch.contentDetails.relatedPlaylists or {}
  return {
    id = ch.id,
    title = ch.snippet and ch.snippet.title,
    custom_url = ch.snippet and ch.snippet.customUrl,
    subscribers = tonumber(st.subscriberCount),
    videos = tonumber(st.videoCount),
    views = tonumber(st.viewCount),
    uploads_playlist = related.uploads,
    privacy = ch.status and ch.status.privacyStatus,
  }
end

-- raw video resources for the ids, in the order given, PAGE ids per call
function M.videos(ids, part)
  local out = {}
  for i = 1, #ids, M.PAGE do
    local batch = {}
    for j = i, math.min(i + M.PAGE - 1, #ids) do batch[#batch + 1] = ids[j] end
    local data = M.call("GET", "/videos", { id = table.concat(batch, ","), part = part })
    for _, item in ipairs(data.items or {}) do out[#out + 1] = item end
  end
  return array(out)
end

-- every item of a playlist, following nextPageToken to the end
function M.playlist_items(playlist_id)
  local out, token = {}, nil
  repeat
    local data = M.call("GET", "/playlistItems", {
      playlistId = playlist_id, part = "snippet,contentDetails",
      maxResults = M.PAGE, pageToken = token,
    })
    for _, item in ipairs(data.items or {}) do
      local sn, cd = item.snippet or {}, item.contentDetails or {}
      out[#out + 1] = {
        id = item.id,
        video_id = cd.videoId or (sn.resourceId and sn.resourceId.videoId),
        position = sn.position,
        published_at = cd.videoPublishedAt or sn.publishedAt,
        title = sn.title,
      }
    end
    token = data.nextPageToken
  until not token
  return array(out)
end

-- ltn12-style source over a file region, in big blocks
local function file_source(path, offset, size)
  local f, err = io.open(path, "rb")
  if not f then error("Cannot open file: " .. err, 0) end
  f:seek("set", offset)
  local remaining = size - offset
  return function()
    if remaining <= 0 then
      f:close()
      return nil
    end
    local chunk = f:read(math.min(M.BLOCK, remaining))
    if not chunk then
      f:close()
      return nil, "file ended early"
    end
    remaining = remaining - #chunk
    return chunk
  end
end

local function put_bytes(session, path, offset, size)
  local headers = { authorization = bearer() }
  if offset >= size then
    -- server has every byte but has not finalized yet: ask again
    headers["content-length"] = "0"
    headers["content-range"] = "bytes */" .. size
    return request{ method = "PUT", url = session, headers = headers }
  end
  headers["content-type"] = "video/*"
  headers["content-length"] = tostring(size - offset)
  if offset > 0 then
    headers["content-range"] = ("bytes %d-%d/%d"):format(offset, size - 1, size)
  end
  return request{
    method = "PUT", url = session, headers = headers,
    source = file_source(path, offset, size),
  }
end

-- ask the session how much it has; nil means "start over"
local function uploaded_offset(session, size)
  local res, err = request{
    method = "PUT", url = session,
    headers = {
      authorization = bearer(),
      ["content-length"] = "0",
      ["content-range"] = "bytes */" .. size,
    },
  }
  if not res then return nil, err end
  if res.status == 200 or res.status == 201 then return size, res end
  if res.status == 308 then
    local last = tostring(res.headers.range or ""):match("bytes=0%-(%d+)")
    return last and (tonumber(last) + 1) or 0
  end
  return nil, M.api_error(res)
end

-- Resumable upload: one POST with the metadata, one PUT with the bytes,
-- resumed from the server's offset after a network error or 5xx.
function M.upload_video(body, params, path)
  local size, err = config.file_size(path)
  if not size then error("Cannot read file: " .. err, 0) end
  local query = { uploadType = "resumable" }
  for k, v in pairs(params) do query[k] = v end
  local res, rerr = request{
    method = "POST",
    url = url_with(M.UPLOAD, "/videos", query),
    headers = {
      authorization = bearer(),
      ["content-type"] = "application/json; charset=UTF-8",
      ["x-upload-content-length"] = tostring(size),
      ["x-upload-content-type"] = "video/*",
    },
    body = json.encode(body),
  }
  if not res then error("YouTube request failed: " .. rerr, 0) end
  if res.status ~= 200 then error(M.api_error(res), 0) end
  local session = res.headers.location
  if not session then error("YouTube did not return an upload session URL", 0) end

  local offset, delay = 0, 1
  for attempt = 1, M.RETRIES do
    local r, perr = put_bytes(session, path, offset, size)
    if r and (r.status == 200 or r.status == 201) then
      return decode(r.body) or {}
    end
    if r and r.status < 500 and r.status ~= 308 and r.status ~= 408 then
      error(M.api_error(r), 0)
    end
    if attempt == M.RETRIES then
      error("Upload failed after " .. M.RETRIES .. " attempts: " ..
        (r and M.api_error(r) or tostring(perr)), 0)
    end
    M.SLEEP(delay)
    delay = math.min(delay * 2, 32)
    local off, status_res = uploaded_offset(session, size)
    if off == size and status_res then return decode(status_res.body) or {} end
    offset = off or 0
  end
end

local IMAGE_TYPES = { jpg = "image/jpeg", jpeg = "image/jpeg", png = "image/png", gif = "image/gif" }

-- an image file's mime type and bytes, within `max` bytes
function M.image_file(path, max, what)
  local ext = path:match("%.(%w+)$")
  local mime = ext and IMAGE_TYPES[ext:lower()]
  if not mime then error(what .. " must be a .jpg, .png or .gif file: " .. path, 0) end
  local bytes, err = config.read_file(path)
  if not bytes then error("Cannot read file: " .. err, 0) end
  if #bytes > max then
    error(("%s is %d bytes; YouTube allows at most %d"):format(what, #bytes, max), 0)
  end
  return mime, bytes
end

-- the thumbnails.set request, validated but not sent: { url, mime, bytes }
function M.thumbnail_request(video_id, path)
  local mime, bytes = M.image_file(path, M.THUMBNAIL_MAX, "Thumbnail")
  return {
    url = url_with(M.UPLOAD, "/thumbnails/set", { videoId = video_id, uploadType = "media" }),
    mime = mime,
    bytes = bytes,
  }
end

function M.set_thumbnail(video_id, path)
  local req = M.thumbnail_request(video_id, path)
  local res, rerr = request{
    method = "POST",
    url = req.url,
    headers = { authorization = bearer(), ["content-type"] = req.mime },
    body = req.bytes,
  }
  if not res then error("YouTube request failed: " .. rerr, 0) end
  if res.status ~= 200 then error(M.api_error(res), 0) end
  return decode(res.body) or {}
end

-- random multipart boundary; tests pin it
function M.BOUNDARY()
  local t = {}
  for i = 1, 12 do t[i] = string.format("%02x", math.random(0, 255)) end
  return "tuba" .. table.concat(t)
end

-- the multipart/related body of a metadata + media upload: { body, content_type }
function M.multipart(meta, mime, bytes)
  local boundary = M.BOUNDARY()
  local body = table.concat({
    "--" .. boundary,
    "Content-Type: application/json; charset=UTF-8",
    "",
    json.encode(meta),
    "--" .. boundary,
    "Content-Type: " .. mime,
    "",
    bytes,
    "--" .. boundary .. "--",
    "",
  }, "\r\n")
  return { body = body, content_type = "multipart/related; boundary=" .. boundary }
end

-- one POST to the upload endpoint with metadata and media in one body
function M.upload_multipart(path, query, meta, mime, bytes)
  local q = { uploadType = "multipart" }
  for k, v in pairs(query or {}) do q[k] = v end
  local part = M.multipart(meta, mime, bytes)
  local res, err = request{
    method = "POST",
    url = url_with(M.UPLOAD, path, q),
    headers = { authorization = bearer(), ["content-type"] = part.content_type },
    body = part.body,
  }
  if not res then error("YouTube request failed: " .. err, 0) end
  if res.status < 200 or res.status >= 300 then error(M.api_error(res), 0) end
  return decode(res.body) or {}
end

-- one POST of raw media to the upload endpoint (uploadType=media)
function M.upload_media(path, query, mime, bytes)
  local q = { uploadType = "media" }
  for k, v in pairs(query or {}) do q[k] = v end
  local res, err = request{
    method = "POST",
    url = url_with(M.UPLOAD, path, q),
    headers = { authorization = bearer(), ["content-type"] = mime },
    body = bytes,
  }
  if not res then error("YouTube request failed: " .. err, 0) end
  if res.status < 200 or res.status >= 300 then error(M.api_error(res), 0) end
  return decode(res.body) or {}
end

-- the caption file must carry timing: SubRip or WebVTT
function M.caption_file(path)
  local bytes, err = config.read_file(path)
  if not bytes then error("Cannot read file: " .. err, 0) end
  local ext = (path:match("%.(%w+)$") or ""):lower()
  local timed = (ext == "vtt" and bytes:match("^\239?\187?\191?WEBVTT"))
    or (ext == "srt" and bytes:match("%d%d:%d%d:%d%d[,%.]%d%d%d%s*%-%->%s*%d%d:%d%d:%d%d"))
  if not timed then
    error("Caption file must be .srt or .vtt with timestamps; YouTube stopped accepting plain " ..
      "transcripts on 2024-04-12: " .. path, 0)
  end
  return bytes, ext == "vtt" and "text/vtt" or "application/octet-stream"
end

function M.playlist_item_body(playlist_id, video_id)
  return {
    snippet = {
      playlistId = playlist_id,
      resourceId = { kind = "youtube#video", videoId = video_id },
    },
  }
end

function M.add_to_playlist(playlist_id, video_id)
  return M.call("POST", "/playlistItems", { part = "snippet" },
    M.playlist_item_body(playlist_id, video_id))
end

return M
