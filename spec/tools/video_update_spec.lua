local H = require("spec.helper")
local youtube = require("tuba.youtube")

-- what a GET videos?part=snippet,status brings back, read-only fields included
local function fetched(extra)
  local v = {
    kind = "youtube#video", etag = "e", id = "v1",
    snippet = {
      publishedAt = "2026-09-01T00:00:00Z", channelId = "UC1", title = "Old title",
      description = "Old description", tags = { "lua talks", "music" }, categoryId = "24",
      thumbnails = { default = { url = "https://i/x.jpg" } }, defaultLanguage = "en",
      defaultAudioLanguage = "en", liveBroadcastContent = "none",
    },
    status = {
      uploadStatus = "processed", privacyStatus = "private", publishAt = "2026-10-01T12:00:00Z",
      license = "youtube", embeddable = true, publicStatsViewable = true,
      selfDeclaredMadeForKids = false, containsSyntheticMedia = true,
    },
  }
  for k, x in pairs(extra or {}) do v[k] = x end
  return v
end

local function fetched_body(item)
  return { id = item.id, snippet = item.snippet, status = item.status, recordingDetails = item.recordingDetails }
end

describe("video_update", function()
  local call = H.tools(before_each, after_each)

  it("PUTs back the fetched parts with only the given fields changed", function()
    local item = fetched()
    local calls = H.fake_http({
      H.json_response(200, { items = { item } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local r, out, units = call("video_update", { video_id = "v1", title = "New title", privacy = "public" })
    assert.equal(51, units)
    assert.is_nil(r.result.isError)
    assert.equal(2, #calls)
    local get, put = H.shape(calls[1]), H.shape(calls[2])
    assert.equal("GET", get.method)
    assert.equal(youtube.API .. "/videos", get.url)
    assert.same({ id = "v1", part = "snippet,status" }, get.query)
    assert.is_nil(get.body)
    assert.equal("PUT", put.method)
    assert.equal(youtube.API .. "/videos", put.url)
    assert.same({ part = "snippet,status" }, put.query)
    local expected = fetched_body(fetched())
    expected.snippet.title = "New title"
    expected.status.privacyStatus = "public"
    expected.status.publishAt = nil
    assert.same(expected, put.body)
    assert.same({
      { field = "snippet.title", from = "Old title", to = "New title" },
      { field = "status.privacyStatus", from = "private", to = "public" },
      { field = "status.publishAt", from = "2026-10-01T12:00:00Z" },
    }, out.changes)
    assert.equal("v1", out.id)
    assert.equal("New title", out.video.title)
    assert.equal("public", out.video.privacy)
  end)

  it("sends only the part it changes, so a label YouTube did not return survives", function()
    local item = fetched()
    item.status.containsSyntheticMedia = nil
    local calls = H.fake_http({
      H.json_response(200, { items = { item } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local _, out = call("video_update", { video_id = "v1", title = "New title" })
    local put = H.shape(calls[2])
    assert.same({ part = "snippet" }, put.query)
    assert.is_nil(put.body.status)
    assert.equal("private", out.video.privacy)
    assert.is_nil(out.warnings)
  end)

  it("warns when a status change may drop the altered-content label", function()
    local item = fetched()
    item.status.containsSyntheticMedia = nil
    H.fake_http({ H.json_response(200, { items = { item } }) })
    local _, out = call("video_update", { video_id = "v1", embeddable = false, dry_run = true })
    assert.same({ part = "status" }, out.query)
    assert.truthy(out.warnings[1]:find("contains_synthetic_media", 1, true))
  end)

  it("needs a field to change", function()
    H.fake_http({})
    local _, text = call("video_update", { video_id = "v1" })
    assert.equal("give at least one field to change", text)
  end)

  it("keeps the existing tag list when tags are not passed", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    call("video_update", { video_id = "v1", description = "Fresh" })
    local put = H.shape(calls[2])
    assert.same({ "lua talks", "music" }, put.body.snippet.tags)
    assert.equal("Fresh", put.body.snippet.description)
    assert.truthy(calls[2].body:find('"tags":["lua talks","music"]', 1, true))
  end)

  it("replaces the tag list exactly when tags are passed, appending nothing", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local _, out = call("video_update", { video_id = "v1", tags = { "parsers" } })
    local put = H.shape(calls[2])
    assert.same({ "parsers" }, put.body.snippet.tags)
    assert.truthy(calls[2].body:find('"tags":["parsers"]', 1, true))
    assert.same({ { field = "snippet.tags", from = { "lua talks", "music" }, to = { "parsers" } } }, out.changes)
  end)

  it("clears the tags when an empty list is passed", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    call("video_update", { video_id = "v1", tags = {} })
    assert.truthy(calls[2].body:find('"tags":[]', 1, true))
  end)

  it("dry_run returns the merged body and the diff without a PUT", function()
    local calls = H.fake_http({ H.json_response(200, { items = { fetched() } }) })
    local _, out = call("video_update", {
      video_id = "v1", title = "New title", made_for_kids = false, embeddable = false, dry_run = true,
    })
    assert.equal(1, #calls)
    assert.is_true(out.dry_run)
    assert.equal("PUT", out.method)
    assert.equal("/videos", out.path)
    assert.same({ part = "snippet,status" }, out.query)
    local expected = fetched_body(fetched())
    expected.snippet.title = "New title"
    expected.status.embeddable = false
    assert.same(expected, out.body)
    assert.same({
      { field = "snippet.title", from = "Old title", to = "New title" },
      { field = "status.embeddable", from = true, to = false },
    }, out.changes)
  end)

  it("maps every updatable field", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched({ recordingDetails = { recordingDate = "2026-01-01T00:00:00Z" } }) } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    call("video_update", {
      video_id = "v1", title = "T", description = "D", tags = { "x" }, category_id = "28",
      language = "de", audio_language = "fr", privacy = "private", publish_at = "2026-11-01T00:00:00Z",
      license = "creativeCommon", embeddable = false, public_stats_viewable = false,
      made_for_kids = true, contains_synthetic_media = false, recording_date = "2026-02-02T00:00:00Z",
    })
    local get, put = H.shape(calls[1]), H.shape(calls[2])
    assert.same({ id = "v1", part = "snippet,status,recordingDetails" }, get.query)
    assert.same({ part = "snippet,status,recordingDetails" }, put.query)
    local sn, st = put.body.snippet, put.body.status
    assert.same({
      publishedAt = "2026-09-01T00:00:00Z", channelId = "UC1", title = "T", description = "D",
      tags = { "x" }, categoryId = "28", thumbnails = { default = { url = "https://i/x.jpg" } },
      defaultLanguage = "de", defaultAudioLanguage = "fr", liveBroadcastContent = "none",
    }, sn)
    assert.same({
      uploadStatus = "processed", privacyStatus = "private", publishAt = "2026-11-01T00:00:00Z",
      license = "creativeCommon", embeddable = false, publicStatsViewable = false,
      selfDeclaredMadeForKids = true, containsSyntheticMedia = false,
    }, st)
    assert.same({ recordingDate = "2026-02-02T00:00:00Z" }, put.body.recordingDetails)
  end)

  it("does not touch the audio language when only language is given", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    call("video_update", { video_id = "v1", language = "de" })
    local sn = H.shape(calls[2]).body.snippet
    assert.equal("de", sn.defaultLanguage)
    assert.equal("en", sn.defaultAudioLanguage)
  end)

  it("validates against the merged status and the text limits", function()
    H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      H.json_response(200, { items = { fetched() } }),
    })
    local r, text = call("video_update", { video_id = "v1", privacy = "public", publish_at = "2026-11-01T00:00:00Z" })
    assert.is_true(r.result.isError)
    assert.equal("publish_at requires privacy = private; YouTube makes the video public at that time", text)
    r, text = call("video_update", { video_id = "v1", title = ("x"):rep(101) })
    assert.is_true(r.result.isError)
    assert.equal("title is 101 characters; YouTube allows at most 100", text)
  end)

  it("fails when the video is not found and when video_id is missing", function()
    H.fake_http({ H.json_response(200, { items = {} }) })
    local r, text = call("video_update", { video_id = "nope", title = "x" })
    assert.is_true(r.result.isError)
    assert.equal("No video with id nope on this channel", text)
    r, text = call("video_update", { title = "x" })
    assert.is_true(r.result.isError)
    assert.equal("video_id is required", text)
  end)
end)
