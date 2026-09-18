local H = require("spec.helper")
local youtube = require("tuba.youtube")

local function hit(id, title)
  return { id = { kind = "youtube#video", videoId = id }, snippet = { title = title, channelTitle = "Ch", channelId = "UC9",
    publishedAt = "2026-09-15T10:00:00Z", description = "d" } }
end

describe("search", function()
  local call = H.tools(before_each, after_each)

  it("GETs search.list with the given filters and marks the cost", function()
    local calls = H.fake_http({ H.json_response(200, { pageInfo = { totalResults = 1234 }, items = { hit("a", "A"), { id = { kind = "youtube#channel", channelId = "x" } } } }) })
    local r, out, units = call("search", { q = "lua talks music", published_after = "2026-09-11", duration = "short", order = "viewCount", max = 10 })
    assert.is_nil(r.result.isError)
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.API .. "/search", req.url)
    assert.same({ part = "snippet", type = "video", q = "lua talks music", publishedAfter = "2026-09-11T00:00:00Z",
      videoDuration = "short", order = "viewCount", maxResults = "10" }, req.query)
    assert.is_nil(req.body)
    assert.equal(100, units)
    assert.same({ q = "lua talks music", total = 1234, results = {
      { id = "a", url = "https://youtu.be/a", title = "A", channel = "Ch", channel_id = "UC9", published_at = "2026-09-15T10:00:00Z", description = "d" },
    } }, out)
  end)

  it("adds stats from one videos.list", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { hit("a", "A"), hit("b", "B") } }),
      H.json_response(200, { items = { { id = "b", statistics = { viewCount = "7", likeCount = "1" }, contentDetails = { duration = "PT30S" } },
        { id = "a", statistics = { viewCount = "99" }, contentDetails = { duration = "PT1M" } } } }),
    })
    local _, out, units = call("search", { q = "x", stats = true })
    assert.equal(2, #calls)
    assert.same({ id = "a,b", part = "contentDetails,statistics" }, H.shape(calls[2]).query)
    assert.equal("25", H.shape(calls[1]).query.maxResults)
    assert.equal(101, units)
    assert.equal(99, out.results[1].views)
    assert.equal("PT1M", out.results[1].duration)
    assert.equal(1, out.results[2].likes)
  end)

  it("validates the date and the size", function()
    H.fake_http({})
    local r, text = call("search", { q = "x", published_after = "yesterday" })
    assert.is_true(r.result.isError)
    assert.equal("published_after must be YYYY-MM-DD or an RFC 3339 time", text)
    r, text = call("search", { q = "x", max = 51 })
    assert.equal("max must be between 1 and 50", text)
  end)
end)
