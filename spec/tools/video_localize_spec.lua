local json = require("dkjson")
local H = require("spec.helper")
local youtube = require("tuba.youtube")

local function fetched(extra)
  local v = { id = "v1", snippet = { title = "T", defaultLanguage = "en", defaultAudioLanguage = "en" },
    localizations = { de = { title = "Alt", description = "Alt d" } } }
  for k, x in pairs(extra or {}) do v[k] = x end
  return v
end

describe("video_localize", function()
  local call = H.tools(before_each, after_each)

  it("GETs localizations, PUTs them back with the given language replaced", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local r, out, units = call("video_localize", { video_id = "v1", language = "fr", title = "Titre", description = "Desc" })
    assert.equal(51, units)
    assert.is_nil(r.result.isError)
    local get, put = H.shape(calls[1]), H.shape(calls[2])
    assert.equal("GET", get.method)
    assert.equal(youtube.API .. "/videos", get.url)
    assert.same({ id = "v1", part = "snippet,localizations" }, get.query)
    assert.equal("PUT", put.method)
    assert.equal(youtube.API .. "/videos", put.url)
    assert.same({ part = "localizations" }, put.query)
    assert.same({ id = "v1", localizations = {
      de = { title = "Alt", description = "Alt d" }, fr = { title = "Titre", description = "Desc" } } }, put.body)
    assert.same({ id = "v1", default_language = "en", languages = { "de", "fr" },
      changes = { { language = "fr", to = { title = "Titre", description = "Desc" } } } }, out)
  end)

  it("takes several languages from a file and reports what changed", function()
    local file = H.tmpfile(json.encode({ de = { title = "Neu" }, vi = { title = "Tiêu đề", description = "Mô tả" } }), ".json")
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local _, out = call("video_localize", { video_id = "v1", file = file })
    os.remove(file)
    assert.same({ de = { title = "Neu" }, vi = { title = "Tiêu đề", description = "Mô tả" } }, H.shape(calls[2]).body.localizations)
    assert.same({
      { language = "de", from = { title = "Alt", description = "Alt d" }, to = { title = "Neu" } },
      { language = "vi", to = { title = "Tiêu đề", description = "Mô tả" } },
    }, out.changes)
  end)

  it("sets the default language from the audio language when the video has none", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { { id = "v1", snippet = { title = "T", defaultAudioLanguage = "en" } } } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local _, out = call("video_localize", { video_id = "v1", language = "de", title = "X" })
    local put = H.shape(calls[2])
    assert.same({ part = "snippet,localizations" }, put.query)
    assert.same({ title = "T", defaultAudioLanguage = "en", defaultLanguage = "en" }, put.body.snippet)
    assert.equal("en", out.default_language)
    H.fake_http({ H.json_response(200, { items = { { id = "v1", snippet = { title = "T" } } } }) })
    local r, text = call("video_localize", { video_id = "v1", language = "de", title = "X" })
    assert.is_true(r.result.isError)
    assert.equal("The video has no default language; pass default_language", text)
  end)

  it("dry_run returns the body without a PUT and validates the text", function()
    local calls = H.fake_http({ H.json_response(200, { items = { fetched() } }) })
    local _, out = call("video_localize", { video_id = "v1", language = "de", title = "Neu", dry_run = true })
    assert.equal(1, #calls)
    assert.same({ dry_run = true, method = "PUT", path = "/videos", query = { part = "localizations" },
      body = { id = "v1", localizations = { de = { title = "Neu" } } },
      changes = { { language = "de", from = { title = "Alt", description = "Alt d" }, to = { title = "Neu" } } } }, out)
    H.fake_http({})
    local r, text = call("video_localize", { video_id = "v1", language = "de", title = ("x"):rep(101) })
    assert.is_true(r.result.isError)
    assert.equal("de title is 101 characters; YouTube allows at most 100", text)
    r, text = call("video_localize", { video_id = "v1", language = "de" })
    assert.equal("localization de has neither title nor description", text)
    r, text = call("video_localize", { video_id = "v1" })
    assert.equal("localizations is empty", text)
    r, text = call("video_localize", { video_id = "v1", language = "not a code", title = "x" })
    assert.truthy(text:find("must be a BCP%-47 code"))
  end)
end)

describe("upload_video with localizations", function()
  local call = H.tools(before_each, after_each)
  local check = require("tuba.check")
  local real_check, file
  before_each(function()
    real_check = check.run
    check.run = function() return { ok = true, problems = {}, warnings = {} } end
    file = H.tmpfile("v", ".mp4")
  end)
  after_each(function()
    check.run = real_check
    os.remove(file)
  end)

  it("puts the translations in the insert body and part", function()
    local locs = H.tmpfile(json.encode({ de = { title = "Hallo" } }), ".json")
    local _, out = call("upload_video", { file = file, title = "Hi", privacy = "private", language = "en", localizations = locs, dry_run = true })
    os.remove(locs)
    assert.same({ part = "snippet,status,localizations" }, out.query)
    assert.same({ de = { title = "Hallo" } }, out.body.localizations)
    local r, text = call("upload_video", { file = file, title = "Hi", privacy = "private", localizations = locs, dry_run = true })
    assert.is_true(r.result.isError)
    assert.truthy(text:find("Cannot read localizations", 1, true))
    locs = H.tmpfile(json.encode({ de = { title = "Hallo" } }), ".json")
    r, text = call("upload_video", { file = file, title = "Hi", privacy = "private", localizations = locs, dry_run = true })
    os.remove(locs)
    assert.equal("localizations need language (the video's default language)", text)
  end)
end)
