local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("analytics_report", function()
  local call = H.tools(before_each, after_each)

  it("GETs v2/reports for channel==MINE and returns names and rows", function()
    local calls = H.fake_http({ H.json_response(200, {
      columnHeaders = {
        { name = "day", columnType = "DIMENSION", dataType = "STRING" },
        { name = "views", columnType = "METRIC", dataType = "INTEGER" },
      },
      rows = { { "2026-09-01", 12 }, { "2026-09-02", 30 } },
    }) })
    local r, out, units = call("analytics_report", {
      start_date = "2026-09-01", end_date = "2026-09-02", metrics = "views,estimatedMinutesWatched",
      dimensions = "day", filters = "video==v1;country==US", sort = "-views", max_results = 5,
    })
    assert.equal(0, units)
    assert.is_nil(r.result.isError)
    assert.equal(1, #calls)
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.ANALYTICS .. "/reports", req.url)
    assert.same({
      ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-02",
      metrics = "views,estimatedMinutesWatched", dimensions = "day", filters = "video==v1;country==US",
      sort = "-views", maxResults = "5",
    }, req.query)
    assert.is_nil(req.body)
    assert.equal("Bearer tok", calls[1].headers.authorization)
    assert.same({ columns = { "day", "views" }, rows = { { "2026-09-01", 12 }, { "2026-09-02", 30 } },
      note = "Days are Pacific time; data lags 2 to 3 days." }, out)
  end)

  it("percent-encodes == and ; and , in the query", function()
    local calls = H.fake_http({ H.json_response(200, {}) })
    call("analytics_report", {
      start_date = "2026-09-01", end_date = "2026-09-02", metrics = "views,likes",
      dimensions = "insightTrafficSourceType", filters = "video==v1;country==US",
    })
    assert.equal(youtube.ANALYTICS .. "/reports?dimensions=insightTrafficSourceType&endDate=2026-09-02" ..
      "&filters=video%3D%3Dv1%3Bcountry%3D%3DUS&ids=channel%3D%3DMINE&metrics=views%2Clikes&startDate=2026-09-01",
      calls[1].url)
  end)

  it("sends only what was given and returns empty arrays for no data", function()
    local calls = H.fake_http({ H.json_response(200, { columnHeaders = {} }) })
    local r, out = call("analytics_report", { start_date = "2026-09-01", end_date = "2026-09-02", metrics = "views" })
    assert.same({ ids = "channel==MINE", startDate = "2026-09-01", endDate = "2026-09-02", metrics = "views" },
      H.shape(calls[1]).query)
    local text = r.result.content[1].text
    assert.truthy(text:find('"columns":[]', 1, true))
    assert.truthy(text:find('"rows":[]', 1, true))
    assert.same({ columns = {}, rows = {}, note = "Days are Pacific time; data lags 2 to 3 days." }, out)
  end)

  it("validates dates and requires metrics", function()
    H.fake_http({})
    local r, text = call("analytics_report", { start_date = "yesterday", end_date = "2026-09-02", metrics = "views" })
    assert.is_true(r.result.isError)
    assert.equal("start_date must be a date as YYYY-MM-DD", text)
    r, text = call("analytics_report", { start_date = "2026-09-01", end_date = "2026-09-02" })
    assert.is_true(r.result.isError)
    assert.equal("metrics is required", text)
  end)
end)
