-- MCP tools. Each handler returns a plain table; RocksMCP encodes it.
local mcp = require("rocksmcp")
local json = require("dkjson")
local auth = require("tuba.auth")
local config = require("tuba.config")
local youtube = require("tuba.youtube")
local video = require("tuba.video")
local defaults = require("tuba.defaults")
local check = require("tuba.check")
local analytics = require("tuba.analytics")
local ledger = require("tuba.ledger")

local S = mcp.schema
local M = {}

M.READ_BACK_DELAY = 5

local function fail(msg) error(msg, 0) end

local PROFILE = S.str("Profile: the directory under ~/.config/tuba holding this channel's credentials; " ..
  "default $TUBA_PROFILE, else \"default\"")

local SKIP_HASH = { profile = true, dry_run = true, confirm = true }

-- what a write tool's ledger line says about the thing it touched
local function record(t, args, res)
  if t.record then return t.record(args, res) end
  local id = res.id or args.video_id or args.id or args.comment_id or args.playlist_id
  local title = res.title or args.title or (type(res.video) == "table" and res.video.title) or nil
  return { id = id, title = title }
end

-- Every handler runs with config.current set to its profile argument, its
-- quota units counted onto the result, and, for a write that was sent, one
-- line appended to the profile's ledger.
local function wrap(t)
  local handler = t.handler
  return function(args, ctx)
    local profile = args.profile
    if profile == nil or profile == json.null then
      profile = nil
    elseif not config.valid_profile(profile) then
      fail("profile must be a plain name such as main")
    end
    local prev = config.current
    -- a dry_run of "true" must never pass for a real run
    for name, schema in pairs(t.input.properties) do
      local v = args[name]
      if schema.type == "boolean" and v ~= nil and v ~= json.null and type(v) ~= "boolean" then
        fail(name .. " must be true or false")
      end
    end
    config.current = profile
    youtube.spent = 0
    local ok, res = pcall(handler, args, ctx)
    local units = youtube.spent
    if type(res) == "table" then res.quota_units = units end
    -- a call that failed halfway still cost its units and may have changed something
    if not ok or type(res) == "table" then
      local result = ok and res or {}
      local sent = result.dry_run ~= true and args.dry_run ~= true
      if sent and (units > 0 or (ok and t.write)) then
        local entry = { profile = config.profile(), tool = t.name, kind = t.write and "write" or "read", quota_units = units,
          failed = not ok or nil }
        if t.write then
          local what = record(t, args, result)
          entry.id, entry.title = what.id, what.title
          local hashed = {}
          for k, v in pairs(args) do
            if not SKIP_HASH[k] then hashed[k] = v end
          end
          entry.body_hash = ledger.fnv1a(ledger.canonical(hashed))
        end
        ledger.append(entry)
      end
    end
    config.current = prev
    if not ok then error(res, 0) end
    return res
  end
end

local function need_string(args, key)
  local v = args[key]
  if type(v) ~= "string" or v == "" then fail(key .. " is required") end
  return v
end

local function need_ids(args, key)
  local v = args[key]
  if type(v) ~= "table" or #v == 0 then fail(key .. " must be a non-empty array of ids") end
  for _, id in ipairs(v) do
    if type(id) ~= "string" or id == "" then fail(key .. " must be non-empty strings") end
  end
  return v
end

local function confirmed(args, tool)
  if args.confirm ~= true then
    fail(tool .. " needs confirm = true; a delete cannot be undone")
  end
end

-- the metadata fields videos.insert and videos.update share
local function metadata_fields()
  return {
    title = S.str("Title, up to 100 characters, no < or >"),
    description = S.str("Description, up to 5000 bytes, no < or >"),
    tags = S.arr(S.str(), "Tags, replacing the whole list. Total length, counting commas and quotes around tags with spaces, up to 500 characters"),
    category_id = S.str("Numeric category id; list ids with video_categories"),
    language = S.str("BCP-47 code of the title/description (e.g. en, pt-BR); list codes with languages. upload_video also uses it for the audio unless audio_language is set"),
    audio_language = S.str("BCP-47 code of the spoken language"),
    privacy = S.enum({ "public", "unlisted", "private" }, "Visibility"),
    publish_at = S.str("RFC 3339 time at which YouTube publishes the video; requires privacy = private"),
    license = S.enum({ "youtube", "creativeCommon" }, "License"),
    embeddable = S.bool("Allow embedding on other sites"),
    public_stats_viewable = S.bool("Show view counts publicly"),
    made_for_kids = S.bool("Self-declared made-for-kids status (COPPA); omitted means the channel default applies"),
    contains_synthetic_media = S.bool("Declare realistic altered or synthetic content"),
    recording_date = S.str("RFC 3339 time the video was recorded"),
  }
end

local function with(fields, extra)
  for k, v in pairs(extra) do fields[k] = v end
  return fields
end

local DRY_RUN = S.bool("Validate and return the exact request that would be sent, without sending it")

local UPLOAD_INPUT = S.obj(with(metadata_fields(), {
  file = S.str("Path to the video file"),
  notify_subscribers = S.bool("Send the upload to subscribers' feeds (YouTube default: true)"),
  auto_levels = S.bool("Let YouTube auto-adjust lighting and color"),
  stabilize = S.bool("Let YouTube stabilize the video"),
  thumbnail = S.str("Path to a .jpg/.png/.gif under 2 MB to set after upload"),
  playlist_id = S.str("Playlist to add the video to after upload"),
  localizations = S.str("Path to a JSON file of translated titles and descriptions, {\"de\": {\"title\": ..., \"description\": ...}, ...}; needs language"),
  skip_check = S.bool("Upload even when video_check reports problems"),
  dry_run = DRY_RUN,
}), { "file", "title", "privacy" })

local UPDATE_INPUT = S.obj(with(metadata_fields(), {
  video_id = S.str("Id of the video to update"),
  dry_run = DRY_RUN,
}), { "video_id" })

local VIDEO_PARTS = "snippet,status,statistics,contentDetails"

local function read_json(path, what)
  local raw, err = config.read_file(path)
  if not raw then fail("Cannot read " .. what .. ": " .. err) end
  local t = json.decode(raw)
  if type(t) ~= "table" then fail(what .. " is not a JSON object: " .. path) end
  return t
end

local function upload(args)
  local from_defaults
  args, from_defaults = defaults.apply(args)
  if type(args.localizations) == "string" then args.localizations = read_json(args.localizations, "localizations") end
  local plan = video.build(args)
  local report
  if args.skip_check ~= true then
    report = check.run({ file = args.file, title = args.title, description = args.description, tags = args.tags })
    if not report.ok then
      fail("video_check found: " .. table.concat(report.problems, "; ") ..
        ". Fix the file or pass skip_check = true.")
    end
  end
  if args.dry_run == true then
    return {
      dry_run = true,
      file = plan.file,
      size = plan.size,
      query = plan.params,
      body = plan.body,
      thumbnail = plan.thumbnail,
      playlist_id = plan.playlist_id,
      from_defaults = youtube.array(from_defaults),
      check = report,
    }
  end
  local res = youtube.upload_video(plan.body, plan.params, plan.file)
  local id = res.id
  local out = {
    id = id,
    url = id and ("https://youtu.be/" .. id) or nil,
    title = res.snippet and res.snippet.title,
    privacy = res.status and res.status.privacyStatus,
    publish_at = res.status and res.status.publishAt,
    upload_status = res.status and res.status.uploadStatus,
    -- from what was sent: the API does not read these two back reliably
    contains_synthetic_media = plan.body.status.containsSyntheticMedia,
    made_for_kids = plan.body.status.selfDeclaredMadeForKids,
    from_defaults = #from_defaults > 0 and youtube.array(from_defaults) or nil,
  }
  local warnings = {}
  if plan.thumbnail then
    local ok, err = pcall(youtube.set_thumbnail, id, plan.thumbnail)
    out.thumbnail_set = ok
    if not ok then warnings[#warnings + 1] = "thumbnail: " .. tostring(err) end
  end
  if plan.playlist_id then
    local ok, err = pcall(youtube.add_to_playlist, plan.playlist_id, id)
    out.added_to_playlist = ok and plan.playlist_id or nil
    if not ok then warnings[#warnings + 1] = "playlist: " .. tostring(err) end
  end
  if #warnings > 0 then out.warnings = youtube.array(warnings) end
  if report and #report.warnings > 0 then out.check_warnings = report.warnings end
  -- one read after a pause, only to confirm privacy and upload status
  if id then
    youtube.SLEEP(M.READ_BACK_DELAY)
    local ok, data = pcall(youtube.call, "GET", "/videos", { id = id, part = "status" })
    local item = ok and data.items and data.items[1]
    if item and item.status then
      out.privacy = item.status.privacyStatus or out.privacy
      out.publish_at = item.status.publishAt or out.publish_at
      out.upload_status = item.status.uploadStatus or out.upload_status
      out.read_back = true
    else
      out.read_back = false
      if not ok then warnings[#warnings + 1] = "read back: " .. tostring(data) out.warnings = youtube.array(warnings) end
    end
  end
  return out
end

local function update(args)
  local a = video.given(args)
  local id = need_string(a, "video_id")
  local parts = video.parts(a)
  if #parts == 0 then fail("give at least one field to change") end
  local fetch = a.recording_date ~= nil and "snippet,status,recordingDetails" or "snippet,status"
  local data = youtube.call("GET", "/videos", { id = id, part = fetch })
  local item = data.items and data.items[1]
  if not item then fail("No video with id " .. id .. " on this channel") end
  local before = video.merge(item, {})
  local merged = video.merge(item, a)
  local changes = video.diff(before, merged)
  -- a part that is sent replaces the whole part, so leave the untouched ones out
  local body = { id = merged.id }
  for _, part in ipairs(parts) do body[part] = merged[part] end
  parts = table.concat(parts, ",")
  local warnings
  if body.status and body.status.containsSyntheticMedia == nil then
    warnings = youtube.array({ "YouTube did not say whether this video has the altered-content label, and changing " ..
      "its status can drop it; pass contains_synthetic_media = true if it is labelled" })
  end
  if a.dry_run == true then
    return {
      dry_run = true,
      method = "PUT",
      path = "/videos",
      query = { part = parts },
      body = body,
      changes = changes,
      warnings = warnings,
    }
  end
  local res = youtube.call("PUT", "/videos", { part = parts }, body)
  for part, v in pairs(merged) do
    if res[part] == nil then res[part] = v end
  end
  return { id = res.id, changes = changes, video = video.summary(res), warnings = warnings }
end

-- summaries in the order of ids, plus the ids YouTube did not return
local function summaries(ids)
  local by_id = {}
  for _, item in ipairs(youtube.videos(ids, VIDEO_PARTS)) do by_id[item.id] = item end
  local videos, missing = {}, {}
  for _, id in ipairs(ids) do
    if by_id[id] then
      videos[#videos + 1] = video.summary(by_id[id])
    else
      missing[#missing + 1] = id
    end
  end
  return youtube.array(videos), #missing > 0 and youtube.array(missing) or nil
end

local ANALYTICS_NOTE = analytics.NOTE

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return setmetatable(out, getmetatable(v))
end

local BRANDING = { description = "description", keywords = "keywords", country = "country", language = "defaultLanguage" }

-- channels.update part=brandingSettings: fetch, copy whole, overwrite the given fields
local function channel_update(a)
  local data = youtube.call("GET", "/channels", { mine = "true", part = "brandingSettings" })
  local ch = data.items and data.items[1]
  if not ch then fail("No YouTube channel on this Google account") end
  local branding = copy(ch.brandingSettings) or {}
  branding.channel = branding.channel or {}
  local changes = {}
  for arg, field in pairs(BRANDING) do
    if a[arg] ~= nil then
      if type(a[arg]) ~= "string" then fail(arg .. " must be a string") end
      local before = branding.channel[field]
      if before ~= a[arg] then changes[#changes + 1] = { field = "channel." .. field, from = before, to = a[arg] } end
      branding.channel[field] = a[arg]
    end
  end
  if a.banner_url then
    branding.image = branding.image or {}
    changes[#changes + 1] = { field = "image.bannerExternalUrl", from = branding.image.bannerExternalUrl, to = a.banner_url }
    branding.image.bannerExternalUrl = a.banner_url
  end
  table.sort(changes, function(x, y) return x.field < y.field end)
  local body = { id = ch.id, brandingSettings = branding }
  if a.dry_run == true then
    return { dry_run = true, method = "PUT", path = "/channels", query = { part = "brandingSettings" }, body = body,
      changes = youtube.array(changes) }
  end
  local res = youtube.call("PUT", "/channels", { part = "brandingSettings" }, body)
  local out = res.brandingSettings and res.brandingSettings.channel or branding.channel
  return { id = res.id or ch.id, description = out.description, keywords = out.keywords, country = out.country,
    language = out.defaultLanguage, changes = youtube.array(changes) }
end

local function playlist_create(a)
  local title = need_string(a, "title")
  local body = { snippet = { title = title, description = a.description }, status = { privacyStatus = a.privacy or "public" } }
  if a.dry_run == true then
    return { dry_run = true, method = "POST", path = "/playlists", query = { part = "snippet,status" }, body = body }
  end
  local res = youtube.call("POST", "/playlists", { part = "snippet,status" }, body)
  return { id = res.id, title = res.snippet and res.snippet.title or title,
    privacy = res.status and res.status.privacyStatus or body.status.privacyStatus,
    url = res.id and ("https://www.youtube.com/playlist?list=" .. res.id) or nil }
end

local function preset_input(extra, required)
  return S.obj(with({
    start_date = S.str("First day, YYYY-MM-DD"),
    end_date = S.str("Last day, YYYY-MM-DD"),
    video_id = S.str("Only this video"),
  }, extra or {}), required or { "start_date", "end_date" })
end

function M.register(srv)
  srv:tool{
    name = "upload_video",
    write = true,
    description = "Upload a video to the authorized YouTube channel with its metadata. " ..
      "Sends exactly the fields given plus the profile's defaults.json under them; nothing else. " ..
      "Costs 1600 quota units. Use dry_run to see the request first and which fields came from defaults.",
    input = UPLOAD_INPUT,
    handler = upload,
  }

  srv:tool{
    name = "video_check",
    description = "Lint before uploading: ffprobe the file (vertical or square, height >= 1080, " ..
      "under 180 s for a Short, audio present, first frame not black), the title (<= 100 characters, no < >, " ..
      "the first 40 as the Shorts feed shows them), description (<= 5000 bytes), tags (<= 500 characters " ..
      "counting commas and quotes), hashtag counts. ok = false on any problem; upload_video runs this unless skip_check.",
    input = S.obj({
      file = S.str("Path to the video file"),
      title = S.str("Title to check"),
      description = S.str("Description to check"),
      tags = S.arr(S.str(), "Tags to check"),
    }, { "file" }),
    handler = function(args)
      return check.run(args)
    end,
  }

  srv:tool{
    name = "defaults_show",
    description = "The profile's upload defaults (defaults.json): " .. table.concat(defaults.ORDER, ", ") ..
      ". upload_video fills these in under the arguments it is given; hashtags_tail is appended to the description.",
    input = S.obj({}),
    handler = function()
      return { profile = config.profile(), path = config.defaults_path(), defaults = youtube.object(defaults.load()) }
    end,
  }

  srv:tool{
    name = "defaults_set",
    description = "Set one upload default for the profile; an empty value removes it. Booleans as true/false.",
    input = S.obj({
      key = S.enum(defaults.ORDER, "Which default"),
      value = S.str("The value; empty removes the key"),
    }, { "key" }),
    handler = function(args)
      local t = defaults.set(need_string(args, "key"), args.value)
      return { profile = config.profile(), path = config.defaults_path(), defaults = youtube.object(t) }
    end,
  }

  srv:tool{
    name = "video_update",
    write = true,
    description = "Change a video's metadata: fetches it, overwrites only the fields given, and sends back only the " ..
      "parts (snippet, status, recordingDetails) they belong to. Making a scheduled video public or unlisted drops its schedule. Tags given replace the list; tags not given stay as they were. " ..
      "Costs 51 quota units. dry_run returns the merged body and the changed fields.",
    input = UPDATE_INPUT,
    handler = update,
  }

  srv:tool{
    name = "video_localize",
    write = true,
    description = "Translated title and description for a video (videos.update part=localizations). One language " ..
      "as arguments, or a JSON file {\"de\": {\"title\": ..., \"description\": ...}, ...}. Existing localizations " ..
      "stay; the given languages replace theirs. Sets the video's default language when it has none. Costs 51 quota units.",
    input = S.obj({
      video_id = S.str("The video"),
      language = S.str("BCP-47 code of the translation, e.g. de"),
      title = S.str("Translated title"),
      description = S.str("Translated description"),
      file = S.str("Path to a JSON file of several languages"),
      default_language = S.str("The video's own language, used only when the video has no defaultLanguage yet " ..
        "(falls back to its audio language)"),
      dry_run = DRY_RUN,
    }, { "video_id" }),
    handler = function(args)
      local a = video.given(args)
      local id = need_string(a, "video_id")
      local given = {}
      if a.file then
        for lang, loc in pairs(read_json(a.file, "localizations file")) do given[lang] = loc end
      end
      if a.language or a.title or a.description then
        given[need_string(a, "language")] = { title = a.title, description = a.description }
      end
      local locs = video.localizations(given)
      local data = youtube.call("GET", "/videos", { id = id, part = "snippet,localizations" })
      local item = data.items and data.items[1]
      if not item then fail("No video with id " .. id .. " on this channel") end
      local body = { id = id, localizations = youtube.object({}) }
      for lang, loc in pairs(item.localizations or {}) do body.localizations[lang] = loc end
      local changes = {}
      for lang, loc in pairs(locs) do
        local before = body.localizations[lang]
        body.localizations[lang] = loc
        changes[#changes + 1] = { language = lang, from = before, to = loc }
      end
      table.sort(changes, function(x, y) return x.language < y.language end)
      local parts = "localizations"
      local snippet = item.snippet or {}
      if not snippet.defaultLanguage then
        local lang = a.default_language or snippet.defaultAudioLanguage
        if not lang then fail("The video has no default language; pass default_language") end
        snippet.defaultLanguage = lang
        body.snippet = snippet
        parts = "snippet,localizations"
      end
      if a.dry_run == true then
        return { dry_run = true, method = "PUT", path = "/videos", query = { part = parts }, body = body, changes = youtube.array(changes) }
      end
      local res = youtube.call("PUT", "/videos", { part = parts }, body)
      local languages = {}
      for lang in pairs(res.localizations or body.localizations) do languages[#languages + 1] = lang end
      table.sort(languages)
      return { id = res.id or id, default_language = snippet.defaultLanguage, languages = youtube.array(languages),
        changes = youtube.array(changes) }
    end,
  }

  srv:tool{
    name = "caption_upload",
    write = true,
    description = "Upload a caption track (captions.insert): an .srt or .vtt file with timestamps; plain " ..
      "transcripts are refused, YouTube stopped timing them on 2024-04-12. Costs 400 quota units.",
    input = S.obj({
      video_id = S.str("The video"),
      file = S.str("Path to the .srt or .vtt file"),
      language = S.str("BCP-47 code of the captions, e.g. vi"),
      name = S.str("Track name shown to viewers; empty for the default"),
      draft = S.bool("Upload as a draft, not shown to viewers"),
      dry_run = DRY_RUN,
    }, { "video_id", "file", "language" }),
    handler = function(args)
      local id, file, language = need_string(args, "video_id"), need_string(args, "file"), need_string(args, "language")
      local bytes, mime = youtube.caption_file(file)
      local meta = { snippet = { videoId = id, language = language, name = args.name or "", isDraft = args.draft == true or nil } }
      if args.dry_run == true then
        return { dry_run = true, method = "POST", url = youtube.UPLOAD .. "/captions", query = { part = "snippet", uploadType = "multipart" },
          body = meta, media_type = mime, size = #bytes }
      end
      local res = youtube.upload_multipart("/captions", { part = "snippet" }, meta, mime, bytes)
      local sn = res.snippet or {}
      return { id = res.id, video_id = sn.videoId or id, language = sn.language or language, name = sn.name, status = sn.status, is_draft = sn.isDraft }
    end,
  }

  srv:tool{
    name = "caption_list",
    description = "Caption tracks of a video: id, language, name, kind, status, draft. Costs 50 quota units.",
    input = S.obj({ video_id = S.str("The video") }, { "video_id" }),
    handler = function(args)
      local id = need_string(args, "video_id")
      local data = youtube.call("GET", "/captions", { videoId = id, part = "snippet" })
      local out = {}
      for _, item in ipairs(data.items or {}) do
        local sn = item.snippet or {}
        out[#out + 1] = { id = item.id, language = sn.language, name = sn.name, kind = sn.trackKind, status = sn.status,
          is_draft = sn.isDraft, last_updated = sn.lastUpdated }
      end
      return { video_id = id, captions = youtube.array(out) }
    end,
  }

  srv:tool{
    name = "caption_delete",
    write = true,
    description = "Delete a caption track by its id (from caption_list). Needs confirm = true. Costs 50 quota units.",
    input = S.obj({
      id = S.str("Caption track id"),
      confirm = S.bool("Must be true"),
      dry_run = DRY_RUN,
    }, { "id" }),
    handler = function(args)
      local id = need_string(args, "id")
      if args.dry_run == true then
        return { dry_run = true, method = "DELETE", path = "/captions", query = { id = id } }
      end
      confirmed(args, "caption_delete")
      youtube.call("DELETE", "/captions", { id = id })
      return { deleted = id }
    end,
  }

  srv:tool{
    name = "comment_post",
    write = true,
    description = "Post a top-level comment on a video (commentThreads.insert). Pinning and hearting are not " ..
      "in the API; do those in Studio. Costs 50 quota units.",
    input = S.obj({
      video_id = S.str("The video"),
      text = S.str("The comment"),
      dry_run = DRY_RUN,
    }, { "video_id", "text" }),
    handler = function(args)
      local id, text = need_string(args, "video_id"), need_string(args, "text")
      local body = { snippet = { videoId = id, topLevelComment = { snippet = { textOriginal = text } } } }
      if args.dry_run == true then
        return { dry_run = true, method = "POST", path = "/commentThreads", query = { part = "snippet" }, body = body }
      end
      local res = youtube.call("POST", "/commentThreads", { part = "snippet" }, body)
      local top = res.snippet and res.snippet.topLevelComment or {}
      return { id = res.id, comment_id = top.id, video_id = id, text = top.snippet and top.snippet.textOriginal or text }
    end,
  }

  srv:tool{
    name = "comment_list",
    description = "Comment threads of a video with their replies, newest first, all pages " ..
      "(1 quota unit per 100). Pinned and hearted state is not in the API.",
    input = S.obj({
      video_id = S.str("The video"),
      max_results = S.int("Stop after this many threads; default all"),
    }, { "video_id" }),
    handler = function(args)
      local id = need_string(args, "video_id")
      local out, token = {}, nil
      local function comment(c)
        local sn = c.snippet or {}
        return { id = c.id, author = sn.authorDisplayName, author_channel_id = sn.authorChannelId and sn.authorChannelId.value,
          text = sn.textOriginal or sn.textDisplay, likes = sn.likeCount, published_at = sn.publishedAt, updated_at = sn.updatedAt }
      end
      repeat
        local data = youtube.call("GET", "/commentThreads", {
          videoId = id, part = "snippet,replies", maxResults = 100, textFormat = "plainText", order = "time", pageToken = token,
        })
        for _, t in ipairs(data.items or {}) do
          local sn = t.snippet or {}
          local row = comment(sn.topLevelComment or {})
          row.thread_id, row.reply_count, row.replies = t.id, sn.totalReplyCount, youtube.array({})
          for _, r in ipairs(t.replies and t.replies.comments or {}) do row.replies[#row.replies + 1] = comment(r) end
          out[#out + 1] = row
          if args.max_results and #out >= args.max_results then break end
        end
        token = data.nextPageToken
      until not token or (args.max_results and #out >= args.max_results)
      return { video_id = id, comments = youtube.array(out) }
    end,
  }

  srv:tool{
    name = "comment_reply",
    write = true,
    description = "Reply to a comment (comments.insert with parentId). Costs 50 quota units.",
    input = S.obj({
      comment_id = S.str("The comment to reply to (its id from comment_list)"),
      text = S.str("The reply"),
      dry_run = DRY_RUN,
    }, { "comment_id", "text" }),
    handler = function(args)
      local parent, text = need_string(args, "comment_id"), need_string(args, "text")
      local body = { snippet = { parentId = parent, textOriginal = text } }
      if args.dry_run == true then
        return { dry_run = true, method = "POST", path = "/comments", query = { part = "snippet" }, body = body }
      end
      local res = youtube.call("POST", "/comments", { part = "snippet" }, body)
      return { id = res.id, parent_id = parent, text = res.snippet and res.snippet.textOriginal or text }
    end,
  }

  srv:tool{
    name = "comment_moderate",
    write = true,
    description = "Set a comment's moderation status on your own video: published, heldForReview or rejected " ..
      "(comments.setModerationStatus). Costs 50 quota units.",
    input = S.obj({
      comment_id = S.str("The comment"),
      status = S.enum({ "published", "heldForReview", "rejected" }, "New status"),
      dry_run = DRY_RUN,
    }, { "comment_id", "status" }),
    handler = function(args)
      local id, status = need_string(args, "comment_id"), need_string(args, "status")
      local query = { id = id, moderationStatus = status }
      if args.dry_run == true then
        return { dry_run = true, method = "POST", path = "/comments/setModerationStatus", query = query }
      end
      youtube.call("POST", "/comments/setModerationStatus", query)
      return { comment_id = id, status = status }
    end,
  }

  srv:tool{
    name = "channel_update",
    write = true,
    description = "Change the channel's description, keywords, country or default language " ..
      "(channels.update part=brandingSettings): fetches the settings, overwrites only what is given, " ..
      "sends the rest back unchanged. Costs 51 quota units.",
    input = S.obj({
      description = S.str("Channel description, up to 1000 characters"),
      keywords = S.str("Channel keywords, space separated, quotes around phrases"),
      country = S.str("ISO 3166-1 alpha-2 country, e.g. VN"),
      language = S.str("BCP-47 default language, e.g. vi"),
      dry_run = DRY_RUN,
    }),
    handler = function(args)
      return channel_update(video.given(args))
    end,
  }

  srv:tool{
    name = "channel_banner_set",
    write = true,
    description = "Upload a channel banner (channelBanners.insert, a .jpg or .png of at least 2048x1152 under " ..
      "6 MB) and point the channel at it (channels.update). Costs 100 quota units.",
    input = S.obj({
      file = S.str("Path to the image"),
      dry_run = DRY_RUN,
    }, { "file" }),
    handler = function(args)
      local file = need_string(args, "file")
      local mime, bytes = youtube.image_file(file, youtube.BANNER_MAX, "Banner")
      if args.dry_run == true then
        return { dry_run = true, method = "POST", url = youtube.UPLOAD .. "/channelBanners/insert",
          query = { uploadType = "media" }, content_type = mime, size = #bytes,
          then_update = { method = "PUT", path = "/channels", query = { part = "brandingSettings" }, field = "image.bannerExternalUrl" } }
      end
      local res = youtube.upload_media("/channelBanners/insert", {}, mime, bytes)
      if not res.url then fail("YouTube returned no banner url") end
      local out = channel_update({ banner_url = res.url })
      return { id = out.id, banner_url = res.url, changes = out.changes }
    end,
  }

  srv:tool{
    name = "playlist_create",
    write = true,
    description = "Create a playlist (playlists.insert). Costs 50 quota units.",
    input = S.obj({
      title = S.str("Playlist title"),
      description = S.str("Playlist description"),
      privacy = S.enum({ "public", "unlisted", "private" }, "Visibility, default public"),
      dry_run = DRY_RUN,
    }, { "title" }),
    handler = function(args)
      return playlist_create(video.given(args))
    end,
  }

  srv:tool{
    name = "bootstrap",
    write = true,
    description = "A fresh channel to ready in one call: log in if the profile has no token, channel_update from " ..
      "the JSON's channel object, create its playlists, write its defaults as defaults.json (a playlist_id that " ..
      "names one of the new playlists by title becomes its id). File: {\"channel\": {description, keywords, country, " ..
      "language}, \"playlists\": [{title, description, privacy}], \"defaults\": {...}}. " ..
      "Costs 51 quota units plus 50 per playlist.",
    input = S.obj({
      file = S.str("Path to the JSON plan"),
      dry_run = DRY_RUN,
    }, { "file" }),
    handler = function(args)
      local plan = read_json(need_string(args, "file"), "bootstrap plan")
      if type(plan.playlists) == "table" then
        for _, p in ipairs(plan.playlists) do need_string(p, "title") end
      end
      if type(plan.defaults) == "table" then
        for k, v in pairs(plan.defaults) do
          if not defaults.KEYS[k] then fail("defaults: unknown key " .. tostring(k)) end
          if type(v) ~= defaults.KEYS[k] then fail("defaults: " .. k .. " must be a " .. defaults.KEYS[k]) end
        end
      end
      local dry = args.dry_run == true
      local out = { profile = config.profile(), dir = config.dir(), dry_run = dry or nil }
      if not auth.status().authorized then
        if dry then out.login = "needed" else auth.login() out.login = "done" end
      end
      if dry and not auth.status().authorized then
        out.channel, out.playlists = plan.channel, plan.playlists
        out.defaults = plan.defaults
        return out
      end
      if type(plan.channel) == "table" then
        local a = video.given(plan.channel)
        a.dry_run = dry or nil
        out.channel = channel_update(a)
      end
      local created, by_title = {}, {}
      if type(plan.playlists) == "table" then
        for _, p in ipairs(plan.playlists) do
          local a = video.given(p)
          a.dry_run = dry or nil
          local res = playlist_create(a)
          created[#created + 1] = res
          if res.id then by_title[res.title or a.title] = res.id end
        end
      end
      out.playlists = youtube.array(created)
      if type(plan.defaults) == "table" then
        local d = {}
        for k, v in pairs(plan.defaults) do d[k] = v end
        if d.playlist_id and by_title[d.playlist_id] then d.playlist_id = by_title[d.playlist_id] end
        if not dry then defaults.save(d) end
        out.defaults = youtube.object(d)
        out.defaults_path = config.defaults_path()
      end
      return out
    end,
  }

  srv:tool{
    name = "video_delete",
    write = true,
    record = function(args, res) return { id = table.concat(res.deleted or {}, ",") } end,
    description = "Delete videos, permanently. Needs confirm = true. Costs 50 quota units per video.",
    input = S.obj({
      ids = S.arr(S.str(), "Ids of the videos to delete"),
      confirm = S.bool("Must be true; a delete cannot be undone"),
      dry_run = DRY_RUN,
    }, { "ids" }),
    handler = function(args)
      local ids = need_ids(args, "ids")
      if args.dry_run == true then
        local requests = {}
        for i, id in ipairs(ids) do
          requests[i] = { method = "DELETE", path = "/videos", query = { id = id } }
        end
        return { dry_run = true, requests = youtube.array(requests) }
      end
      confirmed(args, "video_delete")
      local deleted, failed = {}, {}
      for _, id in ipairs(ids) do
        local ok, err = pcall(youtube.call, "DELETE", "/videos", { id = id })
        if ok then deleted[#deleted + 1] = id
        else failed[#failed + 1] = { id = id, error = tostring(err) } end
      end
      return { deleted = youtube.array(deleted), failed = #failed > 0 and youtube.array(failed) or nil }
    end,
  }

  srv:tool{
    name = "thumbnail_set",
    write = true,
    description = "Set a video's custom thumbnail from a .jpg/.png/.gif under 2 MB. Costs 50 quota units.",
    input = S.obj({
      video_id = S.str("Id of the video"),
      file = S.str("Path to the image"),
      dry_run = DRY_RUN,
    }, { "video_id", "file" }),
    handler = function(args)
      local id, file = need_string(args, "video_id"), need_string(args, "file")
      if args.dry_run == true then
        local req = youtube.thumbnail_request(id, file)
        return { dry_run = true, method = "POST", url = req.url, content_type = req.mime, size = #req.bytes }
      end
      local res = youtube.set_thumbnail(id, file)
      return { video_id = id, thumbnails = res.items and res.items[1] or nil }
    end,
  }

  srv:tool{
    name = "playlist_add",
    write = true,
    description = "Add a video to the end of a playlist. Costs 50 quota units.",
    input = S.obj({
      playlist_id = S.str("Id of the playlist"),
      video_id = S.str("Id of the video"),
      dry_run = DRY_RUN,
    }, { "playlist_id", "video_id" }),
    handler = function(args)
      local pl, id = need_string(args, "playlist_id"), need_string(args, "video_id")
      if args.dry_run == true then
        return {
          dry_run = true, method = "POST", path = "/playlistItems", query = { part = "snippet" },
          body = youtube.playlist_item_body(pl, id),
        }
      end
      local res = youtube.add_to_playlist(pl, id)
      return { id = res.id, playlist_id = pl, video_id = id, position = res.snippet and res.snippet.position }
    end,
  }

  srv:tool{
    name = "playlist_item_delete",
    write = true,
    description = "Remove an item from a playlist by its playlist item id (from playlist_items), " ..
      "not the video id. Needs confirm = true. Costs 50 quota units.",
    input = S.obj({
      id = S.str("Playlist item id"),
      confirm = S.bool("Must be true"),
      dry_run = DRY_RUN,
    }, { "id" }),
    handler = function(args)
      local id = need_string(args, "id")
      if args.dry_run == true then
        return { dry_run = true, method = "DELETE", path = "/playlistItems", query = { id = id } }
      end
      confirmed(args, "playlist_item_delete")
      youtube.call("DELETE", "/playlistItems", { id = id })
      return { deleted = id }
    end,
  }

  srv:tool{
    name = "channel",
    description = "The authorized channel: id, title, handle, counts and the uploads playlist id. 1 quota unit.",
    input = S.obj({}),
    handler = function() return youtube.my_channel() end,
  }

  srv:tool{
    name = "video_list",
    description = "Metadata, status and statistics for videos by id, any number (fetched 50 per call, " ..
      "1 quota unit each). Ids YouTube does not return come back under missing. Known gaps: tags read within " ..
      "about a minute of an insert come back empty (index lag), and contains_synthetic_media and made_for_kids " ..
      "are not returned reliably; upload_video reports those two from what it sent.",
    input = S.obj({ ids = S.arr(S.str(), "Video ids") }, { "ids" }),
    handler = function(args)
      local videos, missing = summaries(need_ids(args, "ids"))
      return { videos = videos, missing = missing }
    end,
  }

  srv:tool{
    name = "playlist_items",
    description = "Every item of a playlist, in order, following pages to the end (1 quota unit per 50). " ..
      "The item id is what playlist_item_delete takes.",
    input = S.obj({ playlist_id = S.str("Playlist id; the channel's uploads playlist comes from channel") }, { "playlist_id" }),
    handler = function(args)
      return { items = youtube.playlist_items(need_string(args, "playlist_id")) }
    end,
  }

  srv:tool{
    name = "my_videos",
    description = "Every video on the authorized channel with metadata, status and statistics, newest first " ..
      "(channel, uploads playlist pages, then 1 quota unit per 50 videos).",
    input = S.obj({}),
    handler = function()
      local ch = youtube.my_channel()
      if not ch.uploads_playlist then fail("Channel has no uploads playlist") end
      local ids = {}
      for i, item in ipairs(youtube.playlist_items(ch.uploads_playlist)) do ids[i] = item.video_id end
      local videos, missing = youtube.array({}), nil
      if #ids > 0 then videos, missing = summaries(ids) end
      return { channel_id = ch.id, uploads_playlist = ch.uploads_playlist, videos = videos, missing = missing }
    end,
  }

  srv:tool{
    name = "search",
    description = "search.list for videos: query, published after a date, duration class, order. Costs 100 quota " ..
      "units per call (a hundredth of the day), so ask once with a good query. With stats, one videos.list " ..
      "adds views, likes and duration. Honours published_after, which yt-dlp search cannot.",
    input = S.obj({
      q = S.str("Search terms"),
      published_after = S.str("Only videos published after this, YYYY-MM-DD or RFC 3339"),
      duration = S.enum({ "short", "medium", "long" }, "short: under 4 min; medium: 4 to 20; long: over 20"),
      order = S.enum({ "date", "viewCount", "relevance", "rating" }, "Sort, default relevance"),
      max = S.int("Results, up to 50, default 25"),
      stats = S.bool("Also fetch views, likes and duration (1 more quota unit)"),
    }, { "q" }),
    handler = function(args)
      local q = need_string(args, "q")
      local after = args.published_after
      if type(after) == "string" and after:match("^%d%d%d%d%-%d%d%-%d%d$") then after = after .. "T00:00:00Z" end
      if after ~= nil and (type(after) ~= "string" or not after:match("^%d%d%d%d%-%d%d%-%d%dT")) then
        fail("published_after must be YYYY-MM-DD or an RFC 3339 time")
      end
      local n = args.max or 25
      if type(n) ~= "number" or n < 1 or n > 50 then fail("max must be between 1 and 50") end
      local data = youtube.call("GET", "/search", {
        part = "snippet", type = "video", q = q, publishedAfter = after, videoDuration = args.duration,
        order = args.order, maxResults = n,
      })
      local out, ids = {}, {}
      for _, item in ipairs(data.items or {}) do
        local id = item.id and item.id.videoId
        local sn = item.snippet or {}
        if id then
          ids[#ids + 1] = id
          out[#out + 1] = { id = id, url = "https://youtu.be/" .. id, title = sn.title, channel = sn.channelTitle,
            channel_id = sn.channelId, published_at = sn.publishedAt, description = sn.description }
        end
      end
      if args.stats == true and #ids > 0 then
        local by_id = {}
        for _, v in ipairs(youtube.videos(ids, "contentDetails,statistics")) do by_id[v.id] = v end
        for _, row in ipairs(out) do
          local v = by_id[row.id]
          if v then
            row.views = tonumber(v.statistics and v.statistics.viewCount)
            row.likes = tonumber(v.statistics and v.statistics.likeCount)
            row.duration = v.contentDetails and v.contentDetails.duration
          end
        end
      end
      return { q = q, total = data.pageInfo and data.pageInfo.totalResults, results = youtube.array(out) }
    end,
  }

  srv:tool{
    name = "video_categories",
    description = "Assignable video categories (id + title) for a region. Use the id as category_id in upload_video.",
    input = S.obj({
      region = S.str("ISO 3166-1 alpha-2 region code, default US"),
      hl = S.str("Language for the titles, e.g. de"),
    }),
    handler = function(args)
      return { categories = youtube.categories(args.region, args.hl) }
    end,
  }

  srv:tool{
    name = "languages",
    description = "Languages YouTube accepts (BCP-47 code + name). Use the code as language in upload_video.",
    input = S.obj({ hl = S.str("Language for the names, e.g. fr") }),
    handler = function(args)
      return { languages = youtube.languages(args.hl) }
    end,
  }

  srv:tool{
    name = "analytics_report",
    description = "A YouTube Analytics query for the authorized channel (ids=channel==MINE). " ..
      "Returns column names and rows. " .. ANALYTICS_NOTE,
    input = S.obj({
      start_date = S.str("First day, YYYY-MM-DD"),
      end_date = S.str("Last day, YYYY-MM-DD"),
      metrics = S.str("Comma-separated metrics, e.g. views,engagedViews,estimatedMinutesWatched,likes"),
      dimensions = S.str("Comma-separated dimensions, e.g. day, video, insightTrafficSourceType"),
      filters = S.str("Semicolon-separated filters, e.g. video==ID;country==US"),
      sort = S.str("Comma-separated sort, - prefix for descending, e.g. -views"),
      max_results = S.int("Maximum rows"),
    }, { "start_date", "end_date", "metrics" }),
    handler = function(args)
      need_string(args, "metrics")
      return analytics.report(args)
    end,
  }

  srv:tool{
    name = "analytics_videos",
    description = "Views, engaged views, stayed_ratio (engagedViews / views), average view percentage and " ..
      "duration, likes per video, most viewed first. " .. ANALYTICS_NOTE,
    input = preset_input({ max_results = S.int("Maximum videos, up to 200 (the default; the API requires it for a per-video report)") }),
    handler = function(args)
      -- dimensions=video is rejected without maxResults unless filtered to one video
      if args.max_results == nil and args.video_id == nil then args.max_results = 200 end
      return analytics.videos(args)
    end,
  }

  srv:tool{
    name = "analytics_daily",
    description = "Views, engaged views, stayed_ratio, minutes watched and subscribers gained per day, " ..
      "for the channel or one video. " .. ANALYTICS_NOTE,
    input = preset_input(),
    handler = analytics.daily,
  }

  srv:tool{
    name = "analytics_traffic",
    description = "Views and engaged views per traffic source type, for the channel or one video. With source, " ..
      "the detail behind that one type (search terms for YT_SEARCH, channels for YT_CHANNEL, sounds for " ..
      "SOUND_PAGE...), top 25; the API offers no detail for SHORTS. " .. ANALYTICS_NOTE,
    input = preset_input({ source = S.enum(analytics.DETAIL_SOURCES, "One traffic source type to break down") }),
    handler = analytics.traffic,
  }

  srv:tool{
    name = "analytics_retention",
    description = "Audience retention of one video: watch ratio at each elapsed-time ratio. " .. ANALYTICS_NOTE,
    input = preset_input(nil, { "start_date", "end_date", "video_id" }),
    handler = function(args)
      need_string(args, "video_id")
      return analytics.retention(args)
    end,
  }

  srv:tool{
    name = "analytics_shorts",
    description = "The verdict on one Short over its last N days (default 7): per day views, engaged views, " ..
      "stayed_ratio, average view percentage and duration, likes, shares, comments; totals; views per traffic " ..
      "source and shorts_share, the fraction the Shorts feed sent. Two Analytics queries. " .. ANALYTICS_NOTE,
    input = S.obj({
      video_id = S.str("The video"),
      days = S.int("How many days back from today, default 7"),
    }, { "video_id" }),
    handler = function(args)
      return analytics.shorts(need_string(args, "video_id"), args.days or 7)
    end,
  }

  srv:tool{
    name = "whoami",
    description = "Authorization status, the profile and its directory, and the channel uploads would go to.",
    input = S.obj({}),
    handler = function()
      local st = auth.status()
      if st.authorized then st.channel = youtube.my_channel() end
      return st
    end,
  }

  srv:tool{
    name = "authorize",
    description = "Run the Google OAuth login for the profile: opens a browser, waits for consent " ..
      "(up to 5 minutes), stores the token in the profile directory. The consent screen is where " ..
      "a brand channel is picked: a second channel on the same Google account is a separate profile " ..
      "with its own token. A new profile borrows client_secret.json from the default profile.",
    input = S.obj({}),
    handler = function()
      auth.login()
      return { authorized = true, profile = config.profile(), dir = config.dir(), channel = youtube.my_channel() }
    end,
  }

  srv:tool{
    name = "profiles",
    description = "Every profile under the tuba config directory with its channel (title, handle, id, " ..
      "subscribers, videos) and whether its token works. One channels.list per profile.",
    input = S.obj({}),
    handler = function()
      local out = {}
      for _, name in ipairs(config.profiles()) do
        local prev = config.current
        config.current = name
        local row = { profile = name, dir = config.dir(), token_valid = false, alias_of = config.alias_of(config.dir()) }
        if row.alias_of then
          row.token_valid = nil
        elseif auth.status().authorized then
          local ok, ch = pcall(youtube.my_channel)
          if ok then
            row.token_valid = true
            row.channel_id, row.title, row.handle = ch.id, ch.title, ch.custom_url
            row.subscribers, row.videos = ch.subscribers, ch.videos
          else
            row.error = tostring(ch)
          end
        else
          row.error = "no token; run tuba auth --profile " .. name
        end
        config.current = prev
        out[#out + 1] = row
      end
      return { base = config.base(), profiles = youtube.array(out) }
    end,
  }

  srv:tool{
    name = "ledger",
    description = "What this profile sent: one line per write (time, tool, id, title, quota units, a hash of the " ..
      "arguments), newest last. all = true includes the reads that cost quota.",
    input = S.obj({
      since = S.str("Only entries from this day (YYYY-MM-DD) or time (RFC 3339 UTC) on"),
      all = S.bool("Include reads"),
    }),
    handler = function(args)
      return { profile = config.profile(), path = config.ledger_path(),
        entries = youtube.array(ledger.read({ since = args.since, all = args.all == true })) }
    end,
  }

  srv:tool{
    name = "quota",
    description = "Today's Data API quota use for the profile, summed from its ledger over the Pacific-time day " ..
      "YouTube resets on, against the 10,000 unit daily budget.",
    input = S.obj({}),
    handler = function()
      return ledger.quota()
    end,
  }

  for _, name in ipairs(srv.registry.tool_order) do
    local t = srv.registry.tools[name]
    t.input.properties.profile = PROFILE
    t.handler = wrap(t)
  end
  return srv
end

return M
