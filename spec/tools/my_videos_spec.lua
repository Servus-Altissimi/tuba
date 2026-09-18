local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("my_videos", function()
  local call = H.tools(before_each, after_each)

  it("goes channel, uploads playlist, videos in one call", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { { id = "UC1", contentDetails = { relatedPlaylists = { uploads = "UU1" } } } } }),
      H.json_response(200, { items = {
        { id = "PI1", snippet = { title = "new", position = 0 }, contentDetails = { videoId = "v2" } },
        { id = "PI2", snippet = { title = "old", position = 1 }, contentDetails = { videoId = "v1" } },
      } }),
      H.json_response(200, { items = {
        { id = "v1", snippet = { title = "old" }, statistics = { viewCount = "1" } },
        { id = "v2", snippet = { title = "new" }, statistics = { viewCount = "2" } },
      } }),
    })
    local r, out, units = call("my_videos")
    assert.equal(3, units)
    assert.is_nil(r.result.isError)
    assert.equal(3, #calls)
    local channel, items, videos = H.shape(calls[1]), H.shape(calls[2]), H.shape(calls[3])
    assert.equal(youtube.API .. "/channels", channel.url)
    assert.same({ mine = "true", part = "snippet,statistics,contentDetails,status" }, channel.query)
    assert.equal(youtube.API .. "/playlistItems", items.url)
    assert.same({ playlistId = "UU1", part = "snippet,contentDetails", maxResults = "50" }, items.query)
    assert.equal(youtube.API .. "/videos", videos.url)
    assert.same({ id = "v2,v1", part = "snippet,status,statistics,contentDetails" }, videos.query)
    for _, req in ipairs({ channel, items, videos }) do
      assert.equal("GET", req.method)
      assert.is_nil(req.body)
    end
    assert.equal("UC1", out.channel_id)
    assert.equal("UU1", out.uploads_playlist)
    assert.equal(2, #out.videos)
    assert.same({ id = "v2", url = "https://youtu.be/v2", title = "new", views = 2 }, out.videos[1])
    assert.same({ id = "v1", url = "https://youtu.be/v1", title = "old", views = 1 }, out.videos[2])
    assert.is_nil(out.missing)
  end)

  it("stops after the playlist when the channel has no videos", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { { id = "UC1", contentDetails = { relatedPlaylists = { uploads = "UU1" } } } } }),
      H.json_response(200, { items = {} }),
    })
    local r, out = call("my_videos")
    assert.equal(2, #calls)
    assert.truthy(r.result.content[1].text:find('"videos":[]', 1, true))
    assert.same({}, out.videos)
  end)
end)
