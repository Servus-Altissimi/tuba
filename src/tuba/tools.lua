-- MCP tools. Each handler returns a plain table; RocksMCP encodes it.
local mcp = require("rocksmcp")
local auth = require("tuba.auth")
local youtube = require("tuba.youtube")
local video = require("tuba.video")

local S = mcp.schema
local M = {}

local UPLOAD_INPUT = S.obj({
  file = S.str("Path to the video file"),
  title = S.str("Title, up to 100 characters, no < or >"),
  privacy = S.enum({ "public", "unlisted", "private" }, "Visibility after upload"),
  description = S.str("Description, up to 5000 bytes, no < or >"),
  tags = S.arr(S.str(), "Tags. Total length, counting commas and quotes around tags with spaces, up to 500 characters"),
  category_id = S.str("Numeric category id; list ids with video_categories"),
  language = S.str("BCP-47 code of the title/description and, unless audio_language is set, the audio (e.g. en, pt-BR); list codes with languages"),
  audio_language = S.str("BCP-47 code of the spoken language when it differs from language"),
  publish_at = S.str("RFC 3339 time at which YouTube publishes the video; requires privacy = private"),
  license = S.enum({ "youtube", "creativeCommon" }, "License"),
  embeddable = S.bool("Allow embedding on other sites"),
  public_stats_viewable = S.bool("Show view counts publicly"),
  made_for_kids = S.bool("Self-declared made-for-kids status (COPPA); omitted means the channel default applies"),
  contains_synthetic_media = S.bool("Declare realistic altered or synthetic content"),
  recording_date = S.str("RFC 3339 time the video was recorded"),
  notify_subscribers = S.bool("Send the upload to subscribers' feeds (YouTube default: true)"),
  auto_levels = S.bool("Let YouTube auto-adjust lighting and color"),
  stabilize = S.bool("Let YouTube stabilize the video"),
  thumbnail = S.str("Path to a .jpg/.png/.gif under 2 MB to set after upload"),
  playlist_id = S.str("Playlist to add the video to after upload"),
  dry_run = S.bool("Validate and return the exact request that would be sent, without uploading"),
}, { "file", "title", "privacy" })

local function upload(args)
  local plan = video.build(args)
  if args.dry_run == true then
    return {
      dry_run = true,
      file = plan.file,
      size = plan.size,
      query = plan.params,
      body = plan.body,
      thumbnail = plan.thumbnail,
      playlist_id = plan.playlist_id,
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
  return out
end

function M.register(srv)
  srv:tool{
    name = "upload_video",
    description = "Upload a video to the authorized YouTube channel with its metadata. " ..
      "Sends exactly the fields given; nothing is added. Costs 1600 quota units. " ..
      "Use dry_run to see the request first.",
    input = UPLOAD_INPUT,
    handler = upload,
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
    name = "whoami",
    description = "Authorization status and the channel uploads would go to.",
    input = S.obj({}),
    handler = function()
      local st = auth.status()
      if st.authorized then st.channel = youtube.my_channel() end
      return st
    end,
  }

  srv:tool{
    name = "authorize",
    description = "Run the Google OAuth login: opens a browser, waits for consent " ..
      "(up to 5 minutes), stores the token. Needs client_secret.json in TUBA_DIR.",
    input = S.obj({}),
    handler = function()
      auth.login()
      return { authorized = true, channel = youtube.my_channel() }
    end,
  }
  return srv
end

return M
