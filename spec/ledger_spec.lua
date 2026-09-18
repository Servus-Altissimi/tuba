local json = require("dkjson")
local H = require("spec.helper")
local config = require("tuba.config")
local ledger = require("tuba.ledger")

describe("ledger", function()
  describe("calendar", function()
    it("converts civil dates to days and back", function()
      assert.equal(0, ledger.days_from_civil(1970, 1, 1))
      assert.equal(20714, ledger.days_from_civil(2026, 9, 18))
      assert.same({ 2026, 9, 18 }, { ledger.civil_from_days(20714) })
      assert.same({ 2024, 2, 29 }, { ledger.civil_from_days(ledger.days_from_civil(2024, 2, 29)) })
    end)

    it("knows when Pacific time is PDT and PST", function()
      local function at(y, m, d, h) return ledger.days_from_civil(y, m, d) * 86400 + h * 3600 end
      assert.equal(-8 * 3600, ledger.pacific_offset(at(2026, 1, 15, 12)))
      assert.equal(-8 * 3600, ledger.pacific_offset(at(2026, 3, 8, 9)))   -- second Sunday of March, 01:00 PST
      assert.equal(-7 * 3600, ledger.pacific_offset(at(2026, 3, 8, 10)))  -- 02:00 PST becomes 03:00 PDT
      assert.equal(-7 * 3600, ledger.pacific_offset(at(2026, 9, 18, 12)))
      assert.equal(-7 * 3600, ledger.pacific_offset(at(2026, 11, 1, 8)))  -- first Sunday of November, 01:00 PDT
      assert.equal(-8 * 3600, ledger.pacific_offset(at(2026, 11, 1, 9)))
    end)

    it("names the Pacific day of an instant with its UTC bounds", function()
      local t = ledger.parse_iso("2026-09-18T05:30:00Z") -- 22:30 the 17th in Los Angeles
      local day, first, last = ledger.pacific_day(t)
      assert.equal("2026-09-17", day)
      assert.equal("2026-09-17T07:00:00Z", ledger.iso(first))
      assert.equal("2026-09-18T07:00:00Z", ledger.iso(last))
      assert.equal("2026-09-18", (ledger.pacific_day(ledger.parse_iso("2026-09-18T07:00:00Z"))))
    end)

    it("parses and prints ISO times", function()
      assert.equal(ledger.days_from_civil(2026, 9, 18) * 86400 + 3600 * 5 + 61, ledger.parse_iso("2026-09-18T05:01:01Z"))
      assert.is_nil(ledger.parse_iso("2026-09-18"))
      assert.equal("2026-09-18T05:01:01Z", ledger.iso(ledger.parse_iso("2026-09-18T05:01:01Z")))
    end)
  end)

  describe("hash", function()
    it("canonicalises key order and arrays", function()
      assert.equal('{"a":[1,2,{"x":"y"}],"b":true}', ledger.canonical({ b = true, a = { 1, 2, { x = "y" } } }))
      assert.equal("[]", ledger.canonical(setmetatable({}, { __jsontype = "array" })))
      assert.equal("{}", ledger.canonical({}))
      assert.equal(ledger.canonical({ title = "T", tags = { "a", "b" } }), ledger.canonical({ tags = { "a", "b" }, title = "T" }))
    end)

    it("is FNV-1a 64", function()
      assert.equal("cbf29ce484222325", ledger.fnv1a(""))
      assert.equal("af63dc4c8601ec8c", ledger.fnv1a("a"))
      assert.equal("85944171f73967e8", ledger.fnv1a("foobar"))
    end)
  end)

  describe("file", function()
    local dir, real_dir, real_now
    before_each(function()
      dir = H.tmpdir()
      real_dir, real_now = config.dir, ledger.NOW
      H.use_dir(dir)
      ledger.NOW = function() return ledger.parse_iso("2026-09-18T12:00:00Z") end
    end)
    after_each(function()
      config.dir, ledger.NOW = real_dir, real_now
      os.execute("rm -rf '" .. dir .. "'")
    end)

    it("appends one line per entry with the keys in order", function()
      assert.is_true(ledger.append({ tool = "video_update", kind = "write", quota_units = 51, id = "v1", title = "T", body_hash = "h" }))
      ledger.append({ tool = "channel", kind = "read", quota_units = 1, time = "2026-09-17T01:00:00Z" })
      local raw = config.read_file(dir .. "/ledger.jsonl")
      assert.equal('{"time":"2026-09-18T12:00:00Z","tool":"video_update","kind":"write","quota_units":51,"id":"v1","title":"T","body_hash":"h"}\n' ..
        '{"time":"2026-09-17T01:00:00Z","tool":"channel","kind":"read","quota_units":1}\n', raw)
    end)

    it("reads writes by default, everything with all, and filters by since", function()
      ledger.append({ tool = "channel", kind = "read", quota_units = 1, time = "2026-09-17T01:00:00Z" })
      ledger.append({ tool = "video_update", kind = "write", quota_units = 51, id = "v1", time = "2026-09-17T02:00:00Z" })
      ledger.append({ tool = "video_delete", kind = "write", quota_units = 50, id = "v2", time = "2026-09-18T02:00:00Z" })
      local w = ledger.read()
      assert.same({ "video_update", "video_delete" }, { w[1].tool, w[2].tool })
      assert.equal(3, #ledger.read({ all = true }))
      assert.same({ "video_delete" }, { ledger.read({ since = "2026-09-18" })[1].tool })
      assert.equal(2, #ledger.read({ since = "2026-09-17T02:00:00Z", all = true }))
      assert.same({}, ledger.read({ since = "2026-09-19" }))
    end)

    it("is empty without a file", function()
      assert.same({}, ledger.read())
      assert.equal(0, ledger.quota().used)
    end)

    it("sums the Pacific day against the budget", function()
      ledger.append({ tool = "upload_video", kind = "write", quota_units = 1600, time = "2026-09-18T06:59:00Z" }) -- still the 17th in LA
      ledger.append({ tool = "upload_video", kind = "write", quota_units = 1600, time = "2026-09-18T07:00:00Z" })
      ledger.append({ tool = "video_list", kind = "read", quota_units = 1, time = "2026-09-18T11:00:00Z" })
      ledger.append({ tool = "video_list", kind = "read", quota_units = 1, time = "2026-09-18T11:30:00Z" })
      ledger.append({ tool = "analytics_daily", kind = "read", quota_units = 0, time = "2026-09-18T11:30:00Z" })
      local q = ledger.quota()
      assert.equal("2026-09-18", q.day)
      assert.equal(1602, q.used)
      assert.equal(10000, q.budget)
      assert.equal(8398, q.remaining)
      assert.equal(3, q.calls)
      assert.same({ upload_video = 1600, video_list = 2 }, q.by_tool)
      assert.equal("2026-09-19T07:00:00Z", q.resets_at)
    end)
  end)
end)
