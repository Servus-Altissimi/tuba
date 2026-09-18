local H = require("spec.helper")
local youtube = require("tuba.youtube")
local analytics = require("tuba.analytics")

describe("analytics_daily", function()
  local call = H.tools(before_each, after_each)

  it("asks per day for the channel and adds stayed_ratio", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = { { name = "day" }, { name = "views" }, { name = "engagedViews" }, { name = "estimatedMinutesWatched" }, { name = "subscribersGained" } },
      rows = { { "2026-09-01", 8, 5, 2.5, 1 } },
    }) })
    local _, out = call("analytics_daily", { start_date = "2026-09-01", end_date = "2026-09-01" })
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.ANALYTICS .. "/reports", req.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-01",
      dimensions = "day", metrics = "views,engagedViews,estimatedMinutesWatched,subscribersGained",
    }, req.query)
    assert.is_nil(req.body)
    assert.same({ columns = { "day", "views", "engagedViews", "estimatedMinutesWatched", "subscribersGained", "stayed_ratio" },
      rows = { { "2026-09-01", 8, 5, 2.5, 1, 0.625 } }, note = analytics.NOTE }, out)
  end)

  it("asks per day for one video", function()
    local calls = H.fake_http({ H.json_response(200, {}) })
    call("analytics_daily", { start_date = "2026-09-01", end_date = "2026-09-07", video_id = "v1" })
    assert.equal("video==v1", H.shape(calls[1]).query.filters)
  end)
end)
