local H = require("spec.helper")
local youtube = require("tuba.youtube")
local analytics = require("tuba.analytics")

describe("analytics_videos", function()
  local call = H.tools(before_each, after_each)

  it("asks per video with engaged views, most viewed first, and adds stayed_ratio", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = { { name = "video" }, { name = "views" }, { name = "engagedViews" }, { name = "averageViewPercentage" },
        { name = "averageViewDuration" }, { name = "likes" } },
      rows = { { "v1", 100, 64, 45.5, 20, 3 }, { "v2", 0, 0, 0, 0, 0 } },
    }) })
    local _, out = call("analytics_videos", { start_date = "2026-09-01", end_date = "2026-09-14" })
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.ANALYTICS .. "/reports", req.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-14",
      dimensions = "video", metrics = "views,engagedViews,averageViewPercentage,averageViewDuration,likes", sort = "-views",
      maxResults = "200",
    }, req.query)
    assert.is_nil(req.body)
    assert.same({ "video", "views", "engagedViews", "averageViewPercentage", "averageViewDuration", "likes", "stayed_ratio" }, out.columns)
    assert.same({ "v1", 100, 64, 45.5, 20, 3, 0.64 }, out.rows[1])
    assert.same({ "v2", 0, 0, 0, 0, 0 }, out.rows[2])
    assert.equal(analytics.NOTE, out.note)
  end)

  it("filters to one video, then needs no row cap", function()
    local calls = H.fake_http({ H.json_response(200, {}) })
    call("analytics_videos", { start_date = "2026-09-01", end_date = "2026-09-14", video_id = "v1" })
    local q = H.shape(calls[1]).query
    assert.equal("video==v1", q.filters)
    assert.is_nil(q.maxResults)
  end)

  it("caps the rows as asked", function()
    local calls = H.fake_http({ H.json_response(200, {}) })
    call("analytics_videos", { start_date = "2026-09-01", end_date = "2026-09-14", max_results = 5 })
    assert.equal("5", H.shape(calls[1]).query.maxResults)
  end)
end)
