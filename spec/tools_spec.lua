local H = require("spec.helper")
local tuba = require("tuba")
local auth = require("tuba.auth")
local config = require("tuba.config")
local youtube = require("tuba.youtube")
local check = require("tuba.check")
local http = require("tuba.http")

describe("MCP tools", function()
  local file, e, dir, slept
  local real = { request = http.request }
  before_each(function()
    slept = nil
    file = H.tmpfile("video", ".mp4")
    dir = H.tmpdir()
    real.dir = config.dir
    H.use_dir(dir)
    e = tuba.server():engine()
    H.init(e)
    for _, k in ipairs({ "upload_video", "set_thumbnail", "add_to_playlist", "categories", "languages", "my_channel" }) do
      real[k] = youtube[k]
    end
    real.status, real.login = auth.status, auth.login
    real.check = check.run
    check.run = function() return { ok = true, problems = {}, warnings = {} } end
    real.sleep, real.token = youtube.SLEEP, auth.access_token
    youtube.SLEEP = function(d) slept = d end
    auth.access_token = function() return "tok" end
  end)
  after_each(function()
    os.remove(file)
    config.dir = real.dir
    os.execute("rm -rf '" .. dir .. "'")
    for k, v in pairs(real) do
      if youtube[k] then youtube[k] = v end
    end
    auth.status, auth.login = real.status, real.login
    check.run = real.check
    youtube.SLEEP, auth.access_token, http.request = real.sleep, real.token, real.request
  end)

  it("lists every tool with required fields", function()
    local r = H.rpc(e, { jsonrpc = "2.0", id = 2, method = "tools/list" })[1].result
    local names = {}
    for i, t in ipairs(r.tools) do names[i] = t.name end
    assert.same({
      "upload_video", "video_check", "defaults_show", "defaults_set", "video_update", "video_localize",
      "caption_upload", "caption_list", "caption_delete", "comment_post", "comment_list", "comment_reply", "comment_moderate",
      "channel_update", "channel_banner_set", "playlist_create", "bootstrap", "video_delete", "thumbnail_set", "playlist_add", "playlist_item_delete",
      "channel", "video_list", "playlist_items", "my_videos", "search", "video_categories", "languages", "analytics_report",
      "analytics_videos", "analytics_daily", "analytics_traffic", "analytics_retention", "analytics_shorts", "whoami",
      "authorize", "profiles", "ledger", "quota",
    }, names)
    for _, t in ipairs(r.tools) do
      assert.equal("string", t.inputSchema.properties.profile.type, t.name .. " takes --profile")
    end
    assert.same({ "file", "title", "privacy" }, r.tools[1].inputSchema.required)
    assert.same({ "public", "unlisted", "private" }, r.tools[1].inputSchema.properties.privacy.enum)
  end)

  it("dry_run returns the request without calling YouTube", function()
    youtube.upload_video = function() error("must not upload") end
    local _, out = H.call(e, 3, "upload_video", {
      file = file, title = "Hi", privacy = "unlisted", tags = { "a", "b" }, dry_run = true,
    })
    assert.is_true(out.dry_run)
    assert.equal(5, out.size)
    assert.same({ snippet = { title = "Hi", tags = { "a", "b" } }, status = { privacyStatus = "unlisted" } }, out.body)
    assert.same({ part = "snippet,status" }, out.query)
    assert.same({}, out.from_defaults)
  end)

  it("merges the profile's defaults under the arguments and says which", function()
    require("tuba.defaults").save({ category_id = "24", contains_synthetic_media = true, made_for_kids = false,
      language = "en", playlist_id = "PL1", notify_subscribers = false, hashtags_tail = "#main" })
    local _, out = H.call(e, 3, "upload_video", {
      file = file, title = "Hi", privacy = "public", language = "vi", description = "d", dry_run = true,
    })
    assert.same({ title = "Hi", description = "d\n\n#main", categoryId = "24", defaultLanguage = "vi",
      defaultAudioLanguage = "vi" }, out.body.snippet)
    assert.same({ privacyStatus = "public", containsSyntheticMedia = true, selfDeclaredMadeForKids = false }, out.body.status)
    assert.same({ part = "snippet,status", notifySubscribers = "false" }, out.query)
    assert.equal("PL1", out.playlist_id)
    assert.same({ "category_id", "contains_synthetic_media", "made_for_kids", "notify_subscribers", "playlist_id", "hashtags_tail" }, out.from_defaults)
  end)

  it("uploads, reports id + url, and reads privacy and upload status back after a pause", function()
    local got
    youtube.upload_video = function(body, params, path)
      got = { body = body, params = params, path = path }
      return { id = "abc", snippet = { title = "Hi" }, status = { privacyStatus = "private", uploadStatus = "uploaded" } }
    end
    local calls = H.fake_http({ H.json_response(200, { items = { { id = "abc", status = { privacyStatus = "private", uploadStatus = "processed" } } } }) })
    local r, out, units = H.call(e, 4, "upload_video", { file = file, title = "Hi", privacy = "private", contains_synthetic_media = true })
    assert.is_nil(r.result.isError)
    assert.equal(file, got.path)
    assert.equal(5, slept)
    assert.same({ id = "abc", part = "status" }, H.shape(calls[1]).query)
    assert.same({ id = "abc", url = "https://youtu.be/abc", title = "Hi", privacy = "private", upload_status = "processed",
      contains_synthetic_media = true, read_back = true }, out)
    assert.equal(1, units)
  end)

  it("keeps the insert's answer when the read back fails", function()
    youtube.upload_video = function() return { id = "abc", status = { privacyStatus = "public", uploadStatus = "uploaded" } } end
    H.fake_http({ H.json_response(500, { error = { message = "later" } }) })
    local _, out = H.call(e, 4, "upload_video", { file = file, title = "Hi", privacy = "public" })
    assert.equal("public", out.privacy)
    assert.equal("uploaded", out.upload_status)
    assert.is_false(out.read_back)
    assert.same({ "read back: YouTube API 500: later" }, out.warnings)
  end)

  it("sets thumbnail and playlist after upload, reporting failures as warnings", function()
    local thumb = H.tmpfile("img", ".jpg")
    youtube.upload_video = function() return { id = "abc" } end
    local thumb_calls, pl_calls = {}, {}
    youtube.set_thumbnail = function(id, path) thumb_calls[#thumb_calls + 1] = { id, path } end
    youtube.add_to_playlist = function(pl, id) pl_calls[#pl_calls + 1] = { pl, id } error("YouTube API 404: no playlist", 0) end
    H.fake_http({ H.json_response(200, { items = {} }) })
    local _, out = H.call(e, 5, "upload_video", {
      file = file, title = "Hi", privacy = "private", thumbnail = thumb, playlist_id = "PL1",
    })
    os.remove(thumb)
    assert.same({ { "abc", thumb } }, thumb_calls)
    assert.same({ { "PL1", "abc" } }, pl_calls)
    assert.is_true(out.thumbnail_set)
    assert.is_nil(out.added_to_playlist)
    assert.same({ "playlist: YouTube API 404: no playlist" }, out.warnings)
    assert.equal("abc", out.id)
    assert.is_false(out.read_back)
  end)

  it("returns validation problems as tool errors", function()
    local r, text = H.call(e, 6, "upload_video", { file = file, title = "Hi" })
    assert.is_true(r.result.isError)
    assert.equal("privacy is required: public, unlisted or private", text)
  end)

  it("returns API problems as tool errors", function()
    youtube.upload_video = function() error("YouTube API 403 (quotaExceeded): nope", 0) end
    local r, text = H.call(e, 7, "upload_video", { file = file, title = "Hi", privacy = "public" })
    assert.is_true(r.result.isError)
    assert.equal("YouTube API 403 (quotaExceeded): nope", text)
  end)

  it("video_categories and languages pass through", function()
    youtube.categories = function(region, hl) return youtube.array({ { id = "1", title = region .. "/" .. tostring(hl) } }) end
    youtube.languages = function(hl) return youtube.array({ { code = "en", name = tostring(hl) } }) end
    local _, cats = H.call(e, 8, "video_categories", { region = "DE", hl = "de" })
    assert.same({ categories = { { id = "1", title = "DE/de" } } }, cats)
    local _, langs = H.call(e, 9, "languages", {})
    assert.same({ languages = { { code = "en", name = "nil" } } }, langs)
  end)

  it("whoami reports status and channel", function()
    auth.status = function() return { authorized = false, hint = "run auth" } end
    local _, out = H.call(e, 10, "whoami", {})
    assert.same({ authorized = false, hint = "run auth" }, out)
    auth.status = function() return { authorized = true } end
    youtube.my_channel = function() return { id = "UC1", title = "Me" } end
    local _, out2 = H.call(e, 11, "whoami", {})
    assert.same({ authorized = true, channel = { id = "UC1", title = "Me" } }, out2)
  end)

  it("authorize runs the login and returns the channel", function()
    local logged = false
    auth.login = function() logged = true end
    youtube.my_channel = function() return { id = "UC1" } end
    local _, out = H.call(e, 12, "authorize", {})
    assert.is_true(logged)
    assert.same({ authorized = true, profile = "default", dir = dir, channel = { id = "UC1" } }, out)
  end)
end)
