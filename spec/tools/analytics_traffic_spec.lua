local H = require("spec.helper")
local youtube = require("tuba.youtube")
local analytics = require("tuba.analytics")

describe("analytics_traffic", function()
  local call = H.tools(before_each, after_each)

  it("asks views and engaged views per traffic source type", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = { { name = "insightTrafficSourceType" }, { name = "views" }, { name = "engagedViews" } },
      rows = { { "SHORTS", 40, 30 }, { "YT_SEARCH", 2, 2 } },
    }) })
    local _, out = call("analytics_traffic", { start_date = "2026-09-01", end_date = "2026-09-14", video_id = "v1" })
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.ANALYTICS .. "/reports", req.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-14",
      dimensions = "insightTrafficSourceType", metrics = "views,engagedViews", filters = "video==v1",
    }, req.query)
    assert.is_nil(req.body)
    assert.same({ columns = { "insightTrafficSourceType", "views", "engagedViews" },
      rows = { { "SHORTS", 40, 30 }, { "YT_SEARCH", 2, 2 } }, note = analytics.NOTE }, out)
  end)

  it("covers the channel without video_id", function()
    local calls = H.fake_http({ H.json_response(200, {}) })
    call("analytics_traffic", { start_date = "2026-09-01", end_date = "2026-09-14" })
    assert.is_nil(H.shape(calls[1]).query.filters)
  end)

  it("breaks one source down by insightTrafficSourceDetail", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = { { name = "insightTrafficSourceDetail" }, { name = "views" }, { name = "engagedViews" } },
      rows = { { "cool whip", 5, 4 } },
    }) })
    local _, out = call("analytics_traffic", { start_date = "2026-09-01", end_date = "2026-09-14", source = "YT_SEARCH", video_id = "v1" })
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-14",
      dimensions = "insightTrafficSourceDetail", metrics = "views,engagedViews",
      filters = "insightTrafficSourceType==YT_SEARCH;video==v1", sort = "-views", maxResults = "25",
    }, H.shape(calls[1]).query)
    assert.same({ { "cool whip", 5, 4 } }, out.rows)
  end)

  it("refuses a source the API cannot break down", function()
    H.fake_http({})
    local r, text = call("analytics_traffic", { start_date = "2026-09-01", end_date = "2026-09-14", source = "SHORTS" })
    assert.is_true(r.result.isError)
    assert.truthy(text:find("the API has no detail for SHORTS", 1, true))
  end)
end)
