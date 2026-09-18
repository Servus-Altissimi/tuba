local H = require("spec.helper")
local tuba = require("tuba")
local auth = require("tuba.auth")
local config = require("tuba.config")
local youtube = require("tuba.youtube")
local check = require("tuba.check")

describe("MCP tools", function()
  local file, e, dir
  local real = {}
  before_each(function()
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

  it("uploads and reports id + url", function()
    local got
    youtube.upload_video = function(body, params, path)
      got = { body = body, params = params, path = path }
      return { id = "abc", snippet = { title = "Hi" }, status = { privacyStatus = "private", uploadStatus = "uploaded" } }
    end
    local r, out = H.call(e, 4, "upload_video", { file = file, title = "Hi", privacy = "private" })
    assert.is_nil(r.result.isError)
    assert.equal(file, got.path)
    assert.same({ id = "abc", url = "https://youtu.be/abc", title = "Hi", privacy = "private", upload_status = "uploaded" }, out)
  end)

  it("sets thumbnail and playlist after upload, reporting failures as warnings", function()
    local thumb = H.tmpfile("img", ".jpg")
    youtube.upload_video = function() return { id = "abc" } end
    local thumb_calls, pl_calls = {}, {}
    youtube.set_thumbnail = function(id, path) thumb_calls[#thumb_calls + 1] = { id, path } end
    youtube.add_to_playlist = function(pl, id) pl_calls[#pl_calls + 1] = { pl, id } error("YouTube API 404: no playlist", 0) end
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
