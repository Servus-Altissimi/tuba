local json = require("dkjson")
local H = require("spec.helper")
local config = require("tuba.config")
local ledger = require("tuba.ledger")

-- the wrapper around every tool: quota units on the result, ledger lines for
-- what was sent, nothing for a dry run
describe("ledger and quota tools", function()
  local call = H.tools(before_each, after_each)
  local real_now
  before_each(function()
    real_now = ledger.NOW
    ledger.NOW = function() return ledger.parse_iso("2026-09-18T12:00:00Z") end
  end)
  after_each(function() ledger.NOW = real_now end)

  local function lines()
    local out = {}
    for line in (config.read_file(config.ledger_path()) or ""):gmatch("[^\n]+") do out[#out + 1] = json.decode(line) end
    return out
  end

  it("records a write with id, title, units and a hash of the arguments", function()
    H.fake_http({
      H.json_response(200, { items = { { id = "v1", snippet = { title = "Old" }, status = { privacyStatus = "public" } } } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local _, _, units = call("video_update", { video_id = "v1", title = "New" })
    assert.equal(51, units)
    local l = lines()
    assert.equal(1, #l)
    assert.same({ time = "2026-09-18T12:00:00Z", profile = "default", tool = "video_update", kind = "write", quota_units = 51,
      id = "v1", title = "New", body_hash = ledger.fnv1a('{"title":"New","video_id":"v1"}') }, l[1])
  end)

  it("records reads that cost quota, skips free ones and dry runs", function()
    H.fake_http({
      H.json_response(200, { items = { { id = "UC1" } } }),
      H.json_response(200, {}),
      H.json_response(200, { items = { { id = "v1", snippet = {}, status = {} } } }),
    })
    local _, _, units = call("channel", {})
    assert.equal(1, units)
    _, _, units = call("analytics_daily", { start_date = "2026-09-01", end_date = "2026-09-02" })
    assert.equal(0, units)
    _, _, units = call("video_update", { video_id = "v1", title = "x", dry_run = true })
    assert.equal(1, units)
    _, _, units = call("video_delete", { ids = { "a" }, dry_run = true })
    assert.equal(0, units)
    local l = lines()
    assert.equal(1, #l)
    assert.same({ time = "2026-09-18T12:00:00Z", profile = "default", tool = "channel", kind = "read", quota_units = 1 }, l[1])
  end)

  it("counts what a failed call cost", function()
    H.fake_http({
      H.json_response(200, { items = { { id = "v1", snippet = {}, status = {} } } }),
      H.json_response(403, { error = { message = "no" } }),
    })
    local r = call("video_update", { video_id = "v1", title = "x" })
    assert.is_true(r.result.isError)
    assert.same({ time = "2026-09-18T12:00:00Z", profile = "default", tool = "video_update", kind = "write", quota_units = 51,
      failed = true, id = "v1", title = "x", body_hash = ledger.fnv1a('{"title":"x","video_id":"v1"}') }, lines()[1])
    local _, q = call("quota", {})
    assert.equal(51, q.used)
  end)

  it("refuses a flag that is not a boolean instead of ignoring it", function()
    local calls = H.fake_http({})
    local _, text = call("video_update", { video_id = "v1", title = "x", dry_run = "true" })
    assert.equal("dry_run must be true or false", text)
    assert.equal(0, #calls)
  end)

  it("names every deleted id in one line", function()
    H.fake_http({ { status = 204, headers = {}, body = "" }, { status = 204, headers = {}, body = "" } })
    local _, _, units = call("video_delete", { ids = { "a", "b" }, confirm = true })
    assert.equal(100, units)
    assert.equal("a,b", lines()[1].id)
    assert.equal(ledger.fnv1a('{"ids":["a","b"]}'), lines()[1].body_hash)
  end)

  it("ledger lists the writes, quota sums the day", function()
    H.fake_http({
      H.json_response(200, { items = { { id = "UC1" } } }),
      { status = 204, headers = {}, body = "" },
    })
    call("channel", {})
    call("playlist_item_delete", { id = "PI1", confirm = true })
    local _, out = call("ledger", {})
    assert.equal(config.ledger_path(), out.path)
    assert.equal(1, #out.entries)
    assert.equal("playlist_item_delete", out.entries[1].tool)
    local _, all = call("ledger", { all = true })
    assert.equal(2, #all.entries)
    local _, none = call("ledger", { since = "2026-09-19" })
    assert.same({}, none.entries)
    local _, q, units = call("quota", {})
    assert.equal(0, units)
    assert.equal("2026-09-18", q.day)
    assert.equal(51, q.used)
    assert.equal(9949, q.remaining)
    assert.same({ channel = 1, playlist_item_delete = 50 }, q.by_tool)
    assert.equal("2026-09-19T07:00:00Z", q.resets_at)
    -- reading the ledger is not itself in the ledger
    assert.equal(2, #lines())
  end)
end)
