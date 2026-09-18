-- MCP tools. Each handler returns a plain table; RocksMCP encodes it.
local mcp = require("rocksmcp")
local json = require("dkjson")
local auth = require("tuba.auth")
local config = require("tuba.config")
local youtube = require("tuba.youtube")
local video = require("tuba.video")
local defaults = require("tuba.defaults")
local check = require("tuba.check")

local S = mcp.schema
local M = {}

local function fail(msg) error(msg, 0) end

local PROFILE = S.str("Profile: the directory under ~/.config/tuba holding this channel's credentials; " ..
  "default $TUBA_PROFILE, else \"default\"")

-- Every handler runs with config.current set to its profile argument.
local function with_profile(handler)
  return function(args, ctx)
    local profile = args.profile
    if profile == nil or profile == json.null then
      profile = nil
    elseif not config.valid_profile(profile) then
      fail("profile must be a plain name such as main")
    end
    local prev = config.current
    config.current = profile
    local ok, res = pcall(handler, args, ctx)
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
  skip_check = S.bool("Upload even when video_check reports problems"),
  dry_run = DRY_RUN,
}), { "file", "title", "privacy" })

local UPDATE_INPUT = S.obj(with(metadata_fields(), {
  video_id = S.str("Id of the video to update"),
  dry_run = DRY_RUN,
}), { "video_id" })

local VIDEO_PARTS = "snippet,status,statistics,contentDetails"

local function upload(args)
  local from_defaults
  args, from_defaults = defaults.apply(args)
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
  return out
end

local function update(args)
  local a = video.given(args)
  local id = need_string(a, "video_id")
  local parts = a.recording_date ~= nil and "snippet,status,recordingDetails" or "snippet,status"
  local data = youtube.call("GET", "/videos", { id = id, part = parts })
  local item = data.items and data.items[1]
  if not item then fail("No video with id " .. id .. " on this channel") end
  local before = video.merge(item, {})
  local body = video.merge(item, a)
  local changes = video.diff(before, body)
  if a.dry_run == true then
    return {
      dry_run = true,
      method = "PUT",
      path = "/videos",
      query = { part = parts },
      body = body,
      changes = changes,
    }
  end
  local res = youtube.call("PUT", "/videos", { part = parts }, body)
  return { id = res.id or id, changes = changes, video = video.summary(res) }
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

local function date(v, name)
  if type(v) ~= "string" or not v:match("^%d%d%d%d%-%d%d%-%d%d$") then
    fail(name .. " must be a date as YYYY-MM-DD")
  end
  return v
end

-- one Analytics API query; q keys are the tool argument names
local function report(q)
  local query = {
    ids = "channel==MINE",
    startDate = date(q.start_date, "start_date"),
    endDate = date(q.end_date, "end_date"),
    metrics = q.metrics,
    dimensions = q.dimensions,
    filters = q.filters,
    sort = q.sort,
    maxResults = q.max_results,
  }
  local data = youtube.call("GET", youtube.ANALYTICS .. "/reports", query)
  local columns = {}
  for i, h in ipairs(data.columnHeaders or {}) do columns[i] = h.name end
  return { columns = youtube.array(columns), rows = youtube.array(data.rows or {}) }
end

local ANALYTICS_NOTE = "Days are Pacific time; data lags 2 to 3 days."

local function preset_input(extra, required)
  return S.obj(with({
    start_date = S.str("First day, YYYY-MM-DD"),
    end_date = S.str("Last day, YYYY-MM-DD"),
    video_id = S.str("Only this video"),
  }, extra or {}), required or { "start_date", "end_date" })
end

local function preset(dimensions, metrics, sort)
  return function(args)
    return report{
      start_date = args.start_date,
      end_date = args.end_date,
      dimensions = dimensions,
      metrics = metrics,
      sort = sort,
      filters = args.video_id and ("video==" .. need_string(args, "video_id")) or nil,
      max_results = args.max_results,
    }
  end
end

function M.register(srv)
  srv:tool{
    name = "upload_video",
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
    description = "Change a video's metadata: fetches its snippet and status, overwrites only the fields " ..
      "given, sends the rest back unchanged. Tags given replace the list; tags not given stay as they were. " ..
      "Costs 51 quota units. dry_run returns the merged body and the changed fields.",
    input = UPDATE_INPUT,
    handler = update,
  }

  srv:tool{
    name = "video_delete",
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
      "1 quota unit each). Ids YouTube does not return come back under missing.",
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
      metrics = S.str("Comma-separated metrics, e.g. views,estimatedMinutesWatched,likes"),
      dimensions = S.str("Comma-separated dimensions, e.g. day, video, insightTrafficSourceType"),
      filters = S.str("Semicolon-separated filters, e.g. video==ID;country==US"),
      sort = S.str("Comma-separated sort, - prefix for descending, e.g. -views"),
      max_results = S.int("Maximum rows"),
    }, { "start_date", "end_date", "metrics" }),
    handler = function(args)
      need_string(args, "metrics")
      return report(args)
    end,
  }

  srv:tool{
    name = "analytics_videos",
    description = "Views, average view percentage and duration, likes per video, most viewed first. " .. ANALYTICS_NOTE,
    input = preset_input({ max_results = S.int("Maximum videos, up to 200 (the default; the API requires it for a per-video report)") }),
    handler = function(args)
      -- dimensions=video is rejected without maxResults unless filtered to one video
      if args.max_results == nil and args.video_id == nil then args.max_results = 200 end
      return preset("video", "views,averageViewPercentage,averageViewDuration,likes", "-views")(args)
    end,
  }

  srv:tool{
    name = "analytics_daily",
    description = "Views, minutes watched and subscribers gained per day, for the channel or one video. " .. ANALYTICS_NOTE,
    input = preset_input(),
    handler = preset("day", "views,estimatedMinutesWatched,subscribersGained"),
  }

  srv:tool{
    name = "analytics_traffic",
    description = "Views per traffic source type, for the channel or one video. " .. ANALYTICS_NOTE,
    input = preset_input(),
    handler = preset("insightTrafficSourceType", "views"),
  }

  srv:tool{
    name = "analytics_retention",
    description = "Audience retention of one video: watch ratio at each elapsed-time ratio. " .. ANALYTICS_NOTE,
    input = preset_input(nil, { "start_date", "end_date", "video_id" }),
    handler = function(args)
      need_string(args, "video_id")
      return preset("elapsedVideoTimeRatio", "audienceWatchRatio")(args)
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

  for _, name in ipairs(srv.registry.tool_order) do
    local t = srv.registry.tools[name]
    t.input.properties.profile = PROFILE
    t.handler = with_profile(t.handler)
  end
  return srv
end

return M
