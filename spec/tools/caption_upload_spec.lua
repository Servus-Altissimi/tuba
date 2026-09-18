local json = require("dkjson")
local H = require("spec.helper")
local youtube = require("tuba.youtube")

local SRT = "1\n00:00:00,000 --> 00:00:01,500\nHello\n\n2\n00:00:01,500 --> 00:00:03,000\nWorld\n"
local VTT = "WEBVTT\n\n00:00.000 --> 00:01.500\nHello\n"

describe("caption_upload", function()
  local call = H.tools(before_each, after_each)
  local real_boundary
  before_each(function()
    real_boundary = youtube.BOUNDARY
    youtube.BOUNDARY = function() return "B" end
  end)
  after_each(function() youtube.BOUNDARY = real_boundary end)

  it("POSTs snippet and file as one multipart body", function()
    local srt = H.tmpfile(SRT, ".srt")
    local calls = H.fake_http({ H.json_response(200, { id = "c1", snippet = { videoId = "v1", language = "vi", name = "Tiếng Việt", status = "serving", isDraft = false } }) })
    local r, out, units = call("caption_upload", { video_id = "v1", file = srt, language = "vi", name = "Tiếng Việt" })
    assert.equal(400, units)
    os.remove(srt)
    assert.is_nil(r.result.isError)
    local req = H.shape(calls[1])
    assert.equal("POST", req.method)
    assert.equal(youtube.UPLOAD .. "/captions", req.url)
    assert.same({ part = "snippet", uploadType = "multipart" }, req.query)
    assert.equal("multipart/related; boundary=B", calls[1].headers["content-type"])
    local meta, media = calls[1].body:match("^%-%-B\r\nContent%-Type: application/json; charset=UTF%-8\r\n\r\n(.-)\r\n%-%-B\r\nContent%-Type: application/octet%-stream\r\n\r\n(.-)\r\n%-%-B%-%-\r\n$")
    assert.same({ snippet = { videoId = "v1", language = "vi", name = "Tiếng Việt" } }, json.decode(meta))
    assert.equal(SRT, media)
    assert.same({ id = "c1", video_id = "v1", language = "vi", name = "Tiếng Việt", status = "serving", is_draft = false }, out)
  end)

  it("sends WebVTT as text/vtt and drafts as isDraft", function()
    local vtt = H.tmpfile(VTT, ".vtt")
    local calls = H.fake_http({ H.json_response(200, { id = "c2" }) })
    call("caption_upload", { video_id = "v1", file = vtt, language = "en", draft = true })
    os.remove(vtt)
    assert.truthy(calls[1].body:find("Content-Type: text/vtt\r\n\r\nWEBVTT", 1, true))
    assert.truthy(calls[1].body:find('"isDraft":true', 1, true))
    assert.truthy(calls[1].body:find('"name":""', 1, true))
  end)

  it("refuses a file without timing", function()
    local txt = H.tmpfile("just words", ".txt")
    local calls = H.fake_http({})
    local r, text = call("caption_upload", { video_id = "v1", file = txt, language = "en" })
    assert.is_true(r.result.isError)
    assert.truthy(text:find("^Caption file must be %.srt or %.vtt with timestamps"))
    local fake = H.tmpfile("no timing here", ".srt")
    r, text = call("caption_upload", { video_id = "v1", file = fake, language = "en" })
    assert.is_true(r.result.isError)
    os.remove(txt)
    os.remove(fake)
    assert.equal(0, #calls)
  end)

  it("dry_run describes the request", function()
    local srt = H.tmpfile(SRT, ".srt")
    local calls = H.fake_http({})
    local _, out = call("caption_upload", { video_id = "v1", file = srt, language = "vi", dry_run = true })
    os.remove(srt)
    assert.equal(0, #calls)
    assert.same({ dry_run = true, method = "POST", url = youtube.UPLOAD .. "/captions",
      query = { part = "snippet", uploadType = "multipart" }, body = { snippet = { videoId = "v1", language = "vi", name = "" } },
      media_type = "application/octet-stream", size = #SRT }, out)
  end)
end)
