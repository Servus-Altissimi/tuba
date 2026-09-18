-- Pre-upload lint: what ffprobe says about the file, what YouTube's limits
-- say about the text, and what the Shorts feed will show of the title.
-- Problems block an upload; warnings are printed and let it through.
local json = require("dkjson")
local config = require("tuba.config")
local youtube = require("tuba.youtube")
local video = require("tuba.video")

local M = {}

M.MIN_HEIGHT = 1080
M.SHORT_MAX_SECONDS = 180
M.FEED_TITLE_CHARS = 40
M.HASHTAGS_MAX = 60
M.HASHTAGS_SHOWN = 3
M.FFPROBE = "ffprobe"
M.FFMPEG = "ffmpeg"

-- run a command, return its output or nil when the binary is missing
function M.RUN(cmd)
  local p = io.popen(cmd .. " 2>&1; echo \"rc=$?\"")
  if not p then return nil end
  local out = p:read("a") or ""
  p:close()
  local rc = tonumber(out:match("rc=(%d+)%s*$"))
  out = out:gsub("rc=%d+%s*$", "")
  if rc == 127 then return nil end
  return out, rc
end

local q = config.shell_quote

-- { width, height, duration, audio, video } or nil, reason
function M.probe(path)
  local out, rc = M.RUN(M.FFPROBE .. " -v error -show_entries stream=codec_type,width,height:format=duration -of json " .. q(path))
  if out == nil then return nil, "ffprobe not found" end
  local data = json.decode(out)
  if rc ~= 0 or type(data) ~= "table" then
    local why = out:match("^%s*(.-)%s*\n") or out
    return nil, "ffprobe could not read the file: " .. why:gsub("^%[[^%]]*%]%s*", "")
  end
  local info = { audio = false, video = false }
  for _, st in ipairs(data.streams or {}) do
    if st.codec_type == "video" and not info.video then
      info.video, info.width, info.height = true, tonumber(st.width), tonumber(st.height)
    elseif st.codec_type == "audio" then
      info.audio = true
    end
  end
  info.duration = tonumber(data.format and data.format.duration)
  return info
end

-- true when the first frame is at least 98% black; nil when ffmpeg is missing
function M.first_frame_black(path)
  local out = M.RUN(M.FFMPEG .. " -nostdin -v info -i " .. q(path) ..
    " -frames:v 1 -vf blackframe=amount=98:threshold=32 -f null -")
  if out == nil then return nil end
  return out:find("pblack:", 1, true) ~= nil
end

local function utf8_prefix(s, n)
  local ok, len = pcall(utf8.len, s)
  if not ok or not len or len <= n then return s, len or #s end
  return s:sub(1, utf8.offset(s, n + 1) - 1), len
end

local function count_hashtags(s)
  local n = 0
  for _ in (s or ""):gmatch("#[%w_]+") do n = n + 1 end
  return n
end

local function given(v)
  if v == nil or v == json.null then return nil end
  return v
end

-- args: file (required), title, description, tags
function M.run(args)
  local problems, warnings = {}, {}
  local function problem(msg) problems[#problems + 1] = msg end
  local function warn(msg) warnings[#warnings + 1] = msg end
  local report = { file = args.file }

  local file = given(args.file)
  if type(file) ~= "string" or file == "" then
    problem("file is required")
  elseif not config.exists(file) then
    problem("Cannot read file: " .. file)
  else
    local info, why = M.probe(file)
    if not info then
      if why == "ffprobe not found" then warn("ffprobe not found; the file was not inspected")
      else problem(why) end
    else
      report.video = info
      if not info.video then
        problem("no video stream")
      else
        info.vertical = info.height >= info.width
        -- 1080p means the short side, whichever way the frame stands
        local short_side = math.min(info.width, info.height)
        if short_side < M.MIN_HEIGHT then
          problem(("%dx%d is under %dp"):format(info.width, info.height, M.MIN_HEIGHT))
        end
        if info.vertical then
          if info.duration and info.duration > M.SHORT_MAX_SECONDS then
            problem(("%.1f s is over the %g s a Short may run"):format(info.duration, M.SHORT_MAX_SECONDS))
          end
        else
          warn(("%dx%d is landscape: not a Short"):format(info.width, info.height))
        end
        local black = M.first_frame_black(file)
        if black == true then problem("first frame is black")
        elseif black == nil then warn("ffmpeg not found; the first frame was not checked") end
      end
      if not info.audio then problem("no audio stream") end
    end
  end

  local title = given(args.title)
  if title ~= nil then
    if type(title) ~= "string" or title == "" then
      problem("title is empty")
    else
      local feed, len = utf8_prefix(title, M.FEED_TITLE_CHARS)
      report.title_feed, report.title_chars = feed, len
      if len > video.TITLE_MAX then problem(("title is %d characters; YouTube allows at most %d"):format(len, video.TITLE_MAX)) end
      if title:find("[<>]") then problem("title may not contain < or >") end
      if len > M.FEED_TITLE_CHARS then
        warn(("the Shorts feed shows about the first %d characters: %q"):format(M.FEED_TITLE_CHARS, feed))
      end
    end
  end

  local description = given(args.description)
  if description ~= nil then
    if type(description) ~= "string" then
      problem("description must be a string")
    else
      report.description_bytes = #description
      if #description > video.DESCRIPTION_MAX then
        problem(("description is %d bytes; YouTube allows at most %d"):format(#description, video.DESCRIPTION_MAX))
      end
      if description:find("[<>]") then problem("description may not contain < or >") end
    end
  end

  local tags = given(args.tags)
  if tags ~= nil then
    if type(tags) ~= "table" then
      problem("tags must be an array of strings")
    else
      local ok, err = pcall(video.apply, { tags = tags }, { snippet = {}, status = {} })
      if ok then report.tags_chars = video.tags_length(tags) else problem(tostring(err)) end
    end
  end

  if title ~= nil or description ~= nil then
    local in_title = type(title) == "string" and count_hashtags(title) or 0
    local in_description = type(description) == "string" and count_hashtags(description) or 0
    report.hashtags = { title = in_title, description = in_description, total = in_title + in_description }
    if in_title + in_description > M.HASHTAGS_MAX then
      warn(("%d hashtags; over %d YouTube ignores all of them"):format(in_title + in_description, M.HASHTAGS_MAX))
    elseif in_title + in_description == 0 then
      warn("no hashtags; three to five give the feed a topic")
    end
    if in_title > M.HASHTAGS_SHOWN then
      warn(("%d hashtags in the title; only the first %d show"):format(in_title, M.HASHTAGS_SHOWN))
    end
  end

  report.ok = #problems == 0
  report.problems = youtube.array(problems)
  report.warnings = youtube.array(warnings)
  return report
end

return M
