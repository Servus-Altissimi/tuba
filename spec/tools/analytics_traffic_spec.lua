local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("analytics_traffic", function()
  local call = H.tools(before_each, after_each)

  it("asks views per traffic source type", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = { { name = "insightTrafficSourceType" }, { name = "views" } },
      rows = { { "SHORTS", 40 }, { "YT_SEARCH", 2 } },
    }) })
    local _, out = call("analytics_traffic", { start_date = "2026-09-01", end_date = "2026-09-14", video_id = "v1" })
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.ANALYTICS .. "/reports", req.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-14",
      dimensions = "insightTrafficSourceType", metrics = "views", filters = "video==v1",
    }, req.query)
    assert.is_nil(req.body)
    assert.same({ columns = { "insightTrafficSourceType", "views" }, rows = { { "SHORTS", 40 }, { "YT_SEARCH", 2 } } }, out)
  end)

  it("covers the channel without video_id", function()
    local calls = H.fake_http({ H.json_response(200, {}) })
    call("analytics_traffic", { start_date = "2026-09-01", end_date = "2026-09-14" })
    assert.is_nil(H.shape(calls[1]).query.filters)
  end)
end)
