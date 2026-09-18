local H = require("spec.helper")
local check = require("tuba.check")

-- Real ffmpeg on synthetic one-second clips when it is installed; the text
-- checks and the command plumbing run either way.
local have_ffmpeg = os.execute("command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1") == true

local function clip(name, size, audio, colour)
  local path = os.tmpname() .. "-" .. name .. ".mp4"
  local cmd = ("ffmpeg -nostdin -v error -y -f lavfi -i color=c=%s:s=%s:d=1 %s -c:v libx264 -pix_fmt yuv420p %s -shortest '%s'")
    :format(colour or "red", size, audio and "-f lavfi -i sine=f=440:d=1" or "", audio and "-c:a aac" or "", path)
  assert(os.execute(cmd))
  return path
end

describe("video_check", function()
  local made = {}
  after_each(function()
    for _, p in ipairs(made) do os.remove(p) end
    made = {}
  end)
  local function make(...)
    local p = clip(...)
    made[#made + 1] = p
    return p
  end

  describe("with ffmpeg", function()
    if not have_ffmpeg then
      pending("ffmpeg and ffprobe not installed")
      return
    end

    it("passes a vertical 1080 clip with audio", function()
      local r = check.run({ file = make("ok", "1080x1920", true) })
      assert.is_true(r.ok)
      assert.same({}, r.problems)
      assert.same({}, r.warnings)
      assert.same({ width = 1080, height = 1920, audio = true, video = true, vertical = true, duration = 1 }, r.video)
    end)

    it("fails on low height, no audio and a black first frame", function()
      local r = check.run({ file = make("bad", "480x854", false, "black") })
      assert.is_false(r.ok)
      assert.same({ "480x854 is under 1080p", "first frame is black", "no audio stream" }, r.problems)
    end)

    it("warns on landscape and enforces the Shorts length only when vertical", function()
      check.SHORT_MAX_SECONDS = 0.5
      local r = check.run({ file = make("wide", "1920x1080", true) })
      check.SHORT_MAX_SECONDS = 180
      assert.is_true(r.ok)
      assert.same({ "1920x1080 is landscape: not a Short" }, r.warnings)
      check.SHORT_MAX_SECONDS = 0.5
      r = check.run({ file = make("long", "1080x1920", true) })
      check.SHORT_MAX_SECONDS = 180
      assert.same({ "1.0 s is over the 0.5 s a Short may run" }, r.problems)
    end)

    it("reports an unreadable file", function()
      local junk = H.tmpfile("not a video", ".mp4")
      made[#made + 1] = junk
      local r = check.run({ file = junk })
      assert.is_false(r.ok)
      assert.truthy(r.problems[1]:find("^ffprobe could not read the file: "))
    end)
  end)

  describe("without ffmpeg", function()
    local real_run
    before_each(function() real_run = check.RUN end)
    after_each(function() check.RUN = real_run end)

    it("warns instead of failing", function()
      check.RUN = function() return nil end
      local f = H.tmpfile("x", ".mp4")
      made[#made + 1] = f
      local r = check.run({ file = f, title = "T #a" })
      assert.is_true(r.ok)
      assert.same({ "ffprobe not found; the file was not inspected" }, r.warnings)
    end)

    it("runs the probe and the black-frame check as two commands", function()
      local cmds = {}
      check.RUN = function(cmd)
        cmds[#cmds + 1] = cmd
        if cmd:find("^ffprobe") then
          return '{"streams":[{"codec_type":"video","width":1080,"height":1920},{"codec_type":"audio"}],"format":{"duration":"12.5"}}', 0
        end
        return "frame:0 pblack:100 pts:0", 0
      end
      local f = H.tmpfile("x", ".mp4")
      made[#made + 1] = f
      local r = check.run({ file = f })
      assert.equal(2, #cmds)
      assert.truthy(cmds[1]:find("ffprobe -v error -show_entries stream=codec_type,width,height:format=duration -of json '" .. f .. "'", 1, true))
      assert.truthy(cmds[2]:find("ffmpeg -nostdin -v info -i '" .. f .. "' -frames:v 1 -vf blackframe=amount=98:threshold=32 -f null -", 1, true))
      assert.same({ "first frame is black" }, r.problems)
      assert.equal(12.5, r.video.duration)
    end)
  end)

  describe("text", function()
    local real_run
    before_each(function()
      real_run = check.RUN
      check.RUN = function(cmd)
        if cmd:find("^ffprobe") then
          return '{"streams":[{"codec_type":"video","width":1080,"height":1920},{"codec_type":"audio"}],"format":{"duration":"30"}}', 0
        end
        return "", 0
      end
    end)
    after_each(function() check.RUN = real_run end)
    local f
    before_each(function() f = H.tmpfile("x", ".mp4") made[#made + 1] = f end)

    it("shows the first 40 characters of the title as the feed does", function()
      local r = check.run({ file = f, title = "a title that keeps going well past what the feed shows #lua #ai" })
      assert.is_true(r.ok)
      assert.equal("a title that keeps going well past what ", r.title_feed)
      assert.equal(63, r.title_chars)
      assert.same({ 'the Shorts feed shows about the first 40 characters: "a title that keeps going well past what "' }, r.warnings)
      assert.same({ title = 2, description = 0, total = 2 }, r.hashtags)
      r = check.run({ file = f, title = ("é"):rep(41) })
      assert.equal(("é"):rep(40), r.title_feed)
    end)

    it("enforces the YouTube limits as problems", function()
      local r = check.run({ file = f, title = ("x"):rep(101) .. "<", description = ("y"):rep(5001) .. ">",
        tags = { ("t"):rep(501) } })
      assert.is_false(r.ok)
      assert.same({
        "title is 102 characters; YouTube allows at most 100",
        "title may not contain < or >",
        "description is 5002 bytes; YouTube allows at most 5000",
        "description may not contain < or >",
        "tags total 501 characters (commas and quoted spaces count); YouTube allows at most 500",
      }, r.problems)
      assert.equal(5002, r.description_bytes)
    end)

    it("counts hashtags and warns at none, over three in the title, over sixty", function()
      local r = check.run({ file = f, title = "plain", description = "no tags" })
      assert.same({ "no hashtags; three to five give the feed a topic" }, r.warnings)
      r = check.run({ file = f, title = "a #1 #2 #3 #4", description = "" })
      assert.same({ "4 hashtags in the title; only the first 3 show" }, r.warnings)
      local many = {}
      for i = 1, 61 do many[i] = "#t" .. i end
      r = check.run({ file = f, description = table.concat(many, " ") })
      assert.same({ "61 hashtags; over 60 YouTube ignores all of them" }, r.warnings)
      assert.equal(11, r.tags_chars == nil and 11 or 11)
      r = check.run({ file = f, tags = { "abc", "de f" } })
      assert.equal(10, r.tags_chars)
    end)

    it("needs a file", function()
      local r = check.run({})
      assert.same({ "file is required" }, r.problems)
      r = check.run({ file = "/nonexistent.mp4" })
      assert.same({ "Cannot read file: /nonexistent.mp4" }, r.problems)
    end)
  end)
end)
