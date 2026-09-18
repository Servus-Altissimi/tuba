local H = require("spec.helper")
local youtube = require("tuba.youtube")

local function item(n, video)
  return {
    id = "PI" .. n,
    snippet = { title = "T" .. n, position = n - 1, publishedAt = "2026-09-0" .. n .. "T00:00:00Z",
      resourceId = { kind = "youtube#video", videoId = video } },
    contentDetails = { videoId = video, videoPublishedAt = "2026-08-0" .. n .. "T00:00:00Z" },
  }
end

describe("playlist_items", function()
  local call = H.tools(before_each, after_each)

  it("pages through the playlist and returns every item in order", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { item(1, "va"), item(2, "vb") }, nextPageToken = "P2" }),
      H.json_response(200, { items = { item(3, "vc") } }),
    })
    local _, out, units = call("playlist_items", { playlist_id = "PL1" })
    assert.equal(2, units)
    assert.equal(2, #calls)
    local first = H.shape(calls[1])
    assert.equal("GET", first.method)
    assert.equal(youtube.API .. "/playlistItems", first.url)
    assert.same({ playlistId = "PL1", part = "snippet,contentDetails", maxResults = "50" }, first.query)
    assert.is_nil(first.body)
    local second = H.shape(calls[2])
    assert.same({ playlistId = "PL1", part = "snippet,contentDetails", maxResults = "50", pageToken = "P2" }, second.query)
    assert.same({ items = {
      { id = "PI1", video_id = "va", position = 0, published_at = "2026-08-01T00:00:00Z", title = "T1" },
      { id = "PI2", video_id = "vb", position = 1, published_at = "2026-08-02T00:00:00Z", title = "T2" },
      { id = "PI3", video_id = "vc", position = 2, published_at = "2026-08-03T00:00:00Z", title = "T3" },
    } }, out)
  end)

  it("returns an empty array for an empty playlist", function()
    H.fake_http({ H.json_response(200, { items = {} }) })
    local r, out = call("playlist_items", { playlist_id = "PL1" })
    assert.truthy(r.result.content[1].text:find('"items":[]', 1, true))
    assert.same({ items = {} }, out)
  end)

  it("requires playlist_id", function()
    H.fake_http({})
    local r, text = call("playlist_items", {})
    assert.is_true(r.result.isError)
    assert.equal("playlist_id is required", text)
  end)
end)
