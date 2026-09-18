local H = require("spec.helper")
local youtube = require("tuba.youtube")

local function thread(n, replies)
  return {
    id = "t" .. n,
    snippet = {
      totalReplyCount = replies and #replies or 0,
      topLevelComment = { id = "c" .. n, snippet = { authorDisplayName = "A" .. n, authorChannelId = { value = "UC" .. n },
        textOriginal = "text " .. n, likeCount = n, publishedAt = "2026-09-1" .. n .. "T00:00:00Z", updatedAt = "2026-09-1" .. n .. "T00:00:00Z" } },
    },
    replies = replies and { comments = replies } or nil,
  }
end

describe("comment_list", function()
  local call = H.tools(before_each, after_each)

  it("pages through the threads with replies", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { thread(1, { { id = "r1", snippet = { authorDisplayName = "B", textOriginal = "reply", likeCount = 0, publishedAt = "2026-09-12T00:00:00Z" } } }) }, nextPageToken = "P2" }),
      H.json_response(200, { items = { thread(2) } }),
    })
    local _, out, units = call("comment_list", { video_id = "v1" })
    assert.equal(2, units)
    assert.equal(2, #calls)
    local first = H.shape(calls[1])
    assert.equal("GET", first.method)
    assert.equal(youtube.API .. "/commentThreads", first.url)
    assert.same({ videoId = "v1", part = "snippet,replies", maxResults = "100", textFormat = "plainText", order = "time" }, first.query)
    assert.equal("P2", H.shape(calls[2]).query.pageToken)
    assert.same({ video_id = "v1", comments = {
      { thread_id = "t1", id = "c1", author = "A1", author_channel_id = "UC1", text = "text 1", likes = 1,
        published_at = "2026-09-11T00:00:00Z", updated_at = "2026-09-11T00:00:00Z", reply_count = 1,
        replies = { { id = "r1", author = "B", text = "reply", likes = 0, published_at = "2026-09-12T00:00:00Z" } } },
      { thread_id = "t2", id = "c2", author = "A2", author_channel_id = "UC2", text = "text 2", likes = 2,
        published_at = "2026-09-12T00:00:00Z", updated_at = "2026-09-12T00:00:00Z", reply_count = 0, replies = {} },
    } }, out)
  end)

  it("stops at max_results", function()
    local calls = H.fake_http({ H.json_response(200, { items = { thread(1), thread(2) }, nextPageToken = "P2" }) })
    local _, out = call("comment_list", { video_id = "v1", max_results = 1 })
    assert.equal(1, #calls)
    assert.equal(1, #out.comments)
  end)
end)
