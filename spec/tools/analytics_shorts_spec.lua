local H = require("spec.helper")
local youtube = require("tuba.youtube")
local analytics = require("tuba.analytics")

describe("analytics_shorts", function()
  local call = H.tools(before_each, after_each)
  local real_now
  before_each(function()
    real_now = analytics.NOW
    analytics.NOW = function() return os.time({ year = 2026, month = 9, day = 18, hour = 12 }) end
  end)
  after_each(function() analytics.NOW = real_now end)

  it("asks per day and per traffic source for one video over the window", function()
    local calls = H.fake_http({
      H.json_response(200, {
        columnHeaders = { { name = "day" }, { name = "views" }, { name = "engagedViews" }, { name = "averageViewPercentage" },
          { name = "averageViewDuration" }, { name = "likes" }, { name = "shares" }, { name = "comments" } },
        rows = { { "2026-09-16", 100, 60, 50.5, 16, 3, 1, 0 }, { "2026-09-17", 20, 5, 40, 12, 1, 0, 2 } },
      }),
      H.json_response(200, {
        columnHeaders = { { name = "insightTrafficSourceType" }, { name = "views" } },
        rows = { { "SHORTS", 90 }, { "YT_SEARCH", 30 } },
      }),
    })
    local r, out, units = call("analytics_shorts", { video_id = "v1", days = 3 })
    assert.equal(0, units)
    assert.is_nil(r.result.isError)
    assert.equal(2, #calls)
    local daily, traffic = H.shape(calls[1]), H.shape(calls[2])
    assert.equal("GET", daily.method)
    assert.equal(youtube.ANALYTICS .. "/reports", daily.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-16", endDate = "2026-09-18", dimensions = "day",
      metrics = "views,engagedViews,averageViewPercentage,averageViewDuration,likes,shares,comments",
      filters = "video==v1", sort = "day",
    }, daily.query)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-16", endDate = "2026-09-18",
      dimensions = "insightTrafficSourceType", metrics = "views", filters = "video==v1",
    }, traffic.query)
    assert.is_nil(daily.body)
    assert.equal("v1", out.video_id)
    assert.equal("2026-09-16", out.start_date)
    assert.equal("2026-09-18", out.end_date)
    assert.same({ "day", "views", "engagedViews", "averageViewPercentage", "averageViewDuration", "likes", "shares", "comments", "stayed_ratio" }, out.columns)
    assert.same({ "2026-09-16", 100, 60, 50.5, 16, 3, 1, 0, 0.6 }, out.rows[1])
    assert.same({ "2026-09-17", 20, 5, 40, 12, 1, 0, 2, 0.25 }, out.rows[2])
    assert.same({ views = 120, engagedViews = 65, stayed_ratio = 0.5417, likes = 4, shares = 1, comments = 2 }, out.totals)
    assert.same({ SHORTS = 90, YT_SEARCH = 30 }, out.traffic)
    assert.equal(0.75, out.shorts_share)
    assert.equal(analytics.NOTE, out.note)
  end)

  it("defaults to seven days and nulls the ratios with no views", function()
    local calls = H.fake_http({
      H.json_response(200, { columnHeaders = { { name = "day" }, { name = "views" }, { name = "engagedViews" } }, rows = {} }),
      H.json_response(200, { columnHeaders = {}, rows = {} }),
    })
    local r, out = call("analytics_shorts", { video_id = "v1" })
    assert.equal("2026-09-12", H.shape(calls[1]).query.startDate)
    assert.equal("2026-09-18", H.shape(calls[1]).query.endDate)
    assert.truthy(r.result.content[1].text:find('"shorts_share":null', 1, true))
    assert.truthy(r.result.content[1].text:find('"traffic":{}', 1, true))
    assert.equal(0, out.totals.views)
  end)

  it("requires video_id and a whole number of days", function()
    H.fake_http({})
    local r, text = call("analytics_shorts", { days = 3 })
    assert.is_true(r.result.isError)
    assert.equal("video_id is required", text)
    r, text = call("analytics_shorts", { video_id = "v1", days = 0 })
    assert.equal("days must be a whole number of at least 1", text)
  end)
end)
