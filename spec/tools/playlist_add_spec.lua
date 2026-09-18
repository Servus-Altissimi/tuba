local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("playlist_add", function()
  local call = H.tools(before_each, after_each)

  it("POSTs a playlist item with the video as resource", function()
    local calls = H.fake_http({ H.json_response(200, { id = "PI1", snippet = { position = 4 } }) })
    local r, out, units = call("playlist_add", { playlist_id = "PL1", video_id = "v1" })
    assert.equal(50, units)
    assert.is_nil(r.result.isError)
    assert.equal(1, #calls)
    local req = H.shape(calls[1])
    assert.equal("POST", req.method)
    assert.equal(youtube.API .. "/playlistItems", req.url)
    assert.same({ part = "snippet" }, req.query)
    assert.same({ snippet = { playlistId = "PL1", resourceId = { kind = "youtube#video", videoId = "v1" } } }, req.body)
    assert.same({ id = "PI1", playlist_id = "PL1", video_id = "v1", position = 4 }, out)
  end)

  it("dry_run returns the request", function()
    local calls = H.fake_http({})
    local _, out = call("playlist_add", { playlist_id = "PL1", video_id = "v1", dry_run = true })
    assert.equal(0, #calls)
    assert.same({
      dry_run = true, method = "POST", path = "/playlistItems", query = { part = "snippet" },
      body = { snippet = { playlistId = "PL1", resourceId = { kind = "youtube#video", videoId = "v1" } } },
    }, out)
  end)

  it("requires both ids", function()
    H.fake_http({})
    local r, text = call("playlist_add", { video_id = "v1" })
    assert.is_true(r.result.isError)
    assert.equal("playlist_id is required", text)
    r, text = call("playlist_add", { playlist_id = "PL1" })
    assert.equal("video_id is required", text)
  end)
end)
