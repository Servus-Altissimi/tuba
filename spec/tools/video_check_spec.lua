local H = require("spec.helper")
local check = require("tuba.check")
local cli = require("tuba.cli")

describe("video_check tool", function()
  local call = H.tools(before_each, after_each)
  local real_run, f
  before_each(function()
    real_run = check.RUN
    check.RUN = function(cmd)
      if cmd:find("^ffprobe") then
        return '{"streams":[{"codec_type":"video","width":720,"height":1280},{"codec_type":"audio"}],"format":{"duration":"20"}}', 0
      end
      return "", 0
    end
    f = H.tmpfile("x", ".mp4")
  end)
  after_each(function()
    check.RUN = real_run
    os.remove(f)
  end)

  it("returns the report, sending nothing", function()
    local calls = H.fake_http({})
    local r, out, units = call("video_check", { file = f, title = "T #a", description = "d", tags = { "x" } })
    assert.equal(0, units)
    assert.is_nil(r.result.isError)
    assert.equal(0, #calls)
    assert.is_false(out.ok)
    assert.same({ "720x1280 is under 1080p" }, out.problems)
    assert.equal("T #a", out.title_feed)
    assert.equal(1, out.tags_chars)
    assert.same({ width = 720, height = 1280, audio = true, video = true, vertical = true, duration = 20 }, out.video)
  end)

  it("exits 1 from the terminal on a problem", function()
    local outs = {}
    local code = cli.run({ "video_check", "--file", f }, function(s) outs[#outs + 1] = s end, function() end)
    assert.equal(1, code)
    assert.truthy(table.concat(outs):find('"ok":false', 1, true))
  end)

  it("blocks upload_video unless skip_check", function()
    local calls = H.fake_http({})
    local r, text = call("upload_video", { file = f, title = "T", privacy = "private" })
    assert.is_true(r.result.isError)
    assert.equal("video_check found: 720x1280 is under 1080p. Fix the file or pass skip_check = true.", text)
    assert.equal(0, #calls)
    local _, out = call("upload_video", { file = f, title = "T", privacy = "private", skip_check = true, dry_run = true })
    assert.is_true(out.dry_run)
    assert.is_nil(out.check)
  end)

  it("hands the lint report and warnings through upload_video", function()
    check.RUN = function(cmd)
      if cmd:find("^ffprobe") then
        return '{"streams":[{"codec_type":"video","width":1080,"height":1920},{"codec_type":"audio"}],"format":{"duration":"20"}}', 0
      end
      return "", 0
    end
    local _, out = call("upload_video", { file = f, title = "T", privacy = "private", dry_run = true })
    assert.is_true(out.check.ok)
    assert.same({ "no hashtags; three to five give the feed a topic" }, out.check.warnings)
    local youtube = require("tuba.youtube")
    local real, real_sleep = youtube.upload_video, youtube.SLEEP
    youtube.upload_video = function() return { id = "v1" } end
    youtube.SLEEP = function() end
    H.fake_http({ H.json_response(200, { items = {} }) })
    local _, up = call("upload_video", { file = f, title = "T", privacy = "private" })
    youtube.upload_video, youtube.SLEEP = real, real_sleep
    assert.equal("v1", up.id)
    assert.same({ "no hashtags; three to five give the feed a topic" }, up.check_warnings)
  end)
end)
