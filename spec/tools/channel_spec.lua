local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("channel", function()
  local call = H.tools(before_each, after_each)

  it("asks for the channel parts and returns the uploads playlist", function()
    local calls = H.fake_http({ H.json_response(200, { items = { {
      id = "UC1",
      snippet = { title = "Me", customUrl = "@me" },
      statistics = { subscriberCount = "10", videoCount = "2", viewCount = "300" },
      contentDetails = { relatedPlaylists = { uploads = "UU1", likes = "" } },
      status = { privacyStatus = "public" },
    } } }) })
    local r, out, units = call("channel")
    assert.equal(1, units)
    assert.is_nil(r.result.isError)
    assert.equal(1, #calls)
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.API .. "/channels", req.url)
    assert.same({ mine = "true", part = "snippet,statistics,contentDetails,status" }, req.query)
    assert.is_nil(req.body)
    assert.same({
      id = "UC1", title = "Me", custom_url = "@me", subscribers = 10, videos = 2, views = 300,
      uploads_playlist = "UU1", privacy = "public",
    }, out)
  end)

  it("errors when the account has no channel", function()
    H.fake_http({ H.json_response(200, { items = {} }) })
    local r, text = call("channel")
    assert.is_true(r.result.isError)
    assert.equal("No YouTube channel on this Google account", text)
  end)
end)
