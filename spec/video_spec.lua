local json = require("dkjson")
local H = require("spec.helper")
local video = require("tuba.video")

describe("video.build", function()
  local file
  setup(function() file = H.tmpfile("bytes", ".mp4") end)
  teardown(function() os.remove(file) end)

  local function build(extra)
    local args = { file = file, title = "T", privacy = "private" }
    for k, v in pairs(extra or {}) do args[k] = v end
    return video.build(args)
  end

  it("sends only what was given", function()
    local plan = build()
    assert.same({ snippet = { title = "T" }, status = { privacyStatus = "private" } }, plan.body)
    assert.same({ part = "snippet,status" }, plan.params)
    assert.equal(5, plan.size)
    assert.is_nil(plan.thumbnail)
    assert.is_nil(plan.playlist_id)
  end)

  it("keeps tags exactly, no injection", function()
    local plan = build({ tags = { "lua", "hello world" } })
    assert.same({ "lua", "hello world" }, plan.body.snippet.tags)
    assert.equal('["lua","hello world"]', json.encode(plan.body.snippet.tags))
  end)

  it("maps every metadata field", function()
    local plan = build({
      description = "d", category_id = 28, language = "en", audio_language = "fr",
      license = "creativeCommon", embeddable = false, public_stats_viewable = true,
      made_for_kids = false, contains_synthetic_media = true,
      publish_at = "2026-10-01T12:00:00Z", recording_date = "2026-09-01T00:00:00+02:00",
      notify_subscribers = false, auto_levels = true, stabilize = false,
      playlist_id = "PL1",
    })
    assert.same({
      title = "T", description = "d", categoryId = "28",
      defaultLanguage = "en", defaultAudioLanguage = "fr",
    }, plan.body.snippet)
    assert.same({
      privacyStatus = "private", publishAt = "2026-10-01T12:00:00Z", license = "creativeCommon",
      embeddable = false, publicStatsViewable = true, selfDeclaredMadeForKids = false,
      containsSyntheticMedia = true,
    }, plan.body.status)
    assert.same({ recordingDate = "2026-09-01T00:00:00+02:00" }, plan.body.recordingDetails)
    assert.same({ part = "snippet,status,recordingDetails", notifySubscribers = "false",
      autoLevels = "true", stabilize = "false" }, plan.params)
    assert.equal("PL1", plan.playlist_id)
  end)

  it("uses language for audio unless overridden", function()
    assert.equal("de", build({ language = "de" }).body.snippet.defaultAudioLanguage)
    assert.is_nil(build({ audio_language = "de" }).body.snippet.defaultLanguage)
  end)

  it("treats JSON null as absent", function()
    local plan = build({ description = json.null, tags = json.null, embeddable = json.null })
    assert.same({ title = "T" }, plan.body.snippet)
    assert.is_nil(plan.body.status.embeddable)
  end)

  it("drops an empty tag list", function()
    assert.is_nil(build({ tags = {} }).body.snippet.tags)
  end)

  it("requires file, title, privacy", function()
    assert.error_matches(function() video.build({ title = "T", privacy = "public" }) end, "file is required")
    assert.error_matches(function() video.build({ file = file, privacy = "public" }) end, "title is required")
    assert.error_matches(function() video.build({ file = file, title = "T" }) end, "privacy is required")
  end)

  it("rejects a missing or empty file", function()
    assert.error_matches(function() build({ file = "/nonexistent/x.mp4" }) end, "Cannot read file")
    local empty = H.tmpfile("")
    assert.error_matches(function() build({ file = empty }) end, "file is empty")
    os.remove(empty)
  end)

  it("enforces YouTube text limits", function()
    assert.error_matches(function() build({ title = ("x"):rep(101) }) end, "title is 101 characters")
    assert.no_error(function() build({ title = ("é"):rep(100) }) end)
    assert.error_matches(function() build({ title = "a<b" }) end, "may not contain")
    assert.error_matches(function() build({ description = ("é"):rep(2501) }) end, "description is 5002 bytes")
  end)

  it("counts tag length the way YouTube does", function()
    assert.equal(0, video.tags_length({}))
    assert.equal(3, video.tags_length({ "abc" }))
    assert.equal(7, video.tags_length({ "abc", "def" }))
    assert.equal(10, video.tags_length({ "abc", "de f" }))
    local tags = {}
    for i = 1, 50 do tags[i] = ("t"):rep(9) end -- 50*9 + 49 = 499
    assert.no_error(function() build({ tags = tags }) end)
    tags[51] = "x" -- 501
    assert.error_matches(function() build({ tags = tags }) end, "tags total 501")
    assert.error_matches(function() build({ tags = { "" } }) end, "non%-empty")
    assert.error_matches(function() build({ tags = "a,b" }) end, "array")
  end)

  it("validates enums, booleans, ids and timestamps", function()
    assert.error_matches(function() build({ privacy = "secret" }) end, "privacy must be one of")
    assert.error_matches(function() build({ license = "mit" }) end, "license must be one of")
    assert.error_matches(function() build({ embeddable = "yes" }) end, "embeddable must be true or false")
    assert.error_matches(function() build({ category_id = "gaming" }) end, "category_id must be numeric")
    assert.error_matches(function() build({ publish_at = "tomorrow" }) end, "RFC 3339")
    assert.error_matches(function() build({ recording_date = "2026-09-01" }) end, "RFC 3339")
  end)

  it("refuses publish_at unless private", function()
    assert.error_matches(function()
      build({ privacy = "public", publish_at = "2026-10-01T12:00:00Z" })
    end, "publish_at requires privacy = private")
  end)

  it("checks the thumbnail exists", function()
    assert.error_matches(function() build({ thumbnail = "/nonexistent.jpg" }) end, "Cannot read thumbnail")
    local thumb = H.tmpfile("img", ".jpg")
    assert.equal(thumb, build({ thumbnail = thumb }).thumbnail)
    os.remove(thumb)
  end)
end)
