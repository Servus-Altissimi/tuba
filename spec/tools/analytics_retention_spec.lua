local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("analytics_retention", function()
  local call = H.tools(before_each, after_each)

  it("asks audienceWatchRatio by elapsedVideoTimeRatio for one video", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = { { name = "elapsedVideoTimeRatio" }, { name = "audienceWatchRatio" } },
      rows = { { 0, 1 }, { 0.5, 0.6 }, { 1, 0.2 } },
    }) })
    local _, out = call("analytics_retention", { start_date = "2026-09-01", end_date = "2026-09-14", video_id = "v1" })
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.ANALYTICS .. "/reports", req.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-14",
      dimensions = "elapsedVideoTimeRatio", metrics = "audienceWatchRatio", filters = "video==v1",
    }, req.query)
    assert.is_nil(req.body)
    assert.same({ columns = { "elapsedVideoTimeRatio", "audienceWatchRatio" }, rows = { { 0, 1 }, { 0.5, 0.6 }, { 1, 0.2 } },
      note = "Days are Pacific time; data lags 2 to 3 days." }, out)
  end)

  it("requires video_id", function()
    local calls = H.fake_http({})
    local r, text = call("analytics_retention", { start_date = "2026-09-01", end_date = "2026-09-14" })
    assert.is_true(r.result.isError)
    assert.equal("video_id is required", text)
    assert.equal(0, #calls)
  end)
end)
