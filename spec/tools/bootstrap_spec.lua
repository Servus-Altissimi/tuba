local json = require("dkjson")
local H = require("spec.helper")
local auth = require("tuba.auth")
local config = require("tuba.config")
local defaults = require("tuba.defaults")

local PLAN = {
  channel = { description = "Lua talks in Vietnamese", keywords = '"lua talks" vietnamese', country = "VN", language = "vi" },
  playlists = { { title = "Dubs", privacy = "public" }, { title = "Drafts", privacy = "unlisted" } },
  defaults = { category_id = "24", language = "vi", contains_synthetic_media = true, made_for_kids = false, playlist_id = "Dubs" },
}

describe("bootstrap", function()
  local call = H.tools(before_each, after_each)
  local file, real_status, real_login
  before_each(function()
    file = H.tmpfile(json.encode(PLAN), ".json")
    real_status, real_login = auth.status, auth.login
    auth.status = function() return { authorized = true } end
  end)
  after_each(function()
    os.remove(file)
    auth.status, auth.login = real_status, real_login
  end)

  it("updates the channel, creates the playlists and writes defaults with the playlist id", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { { id = "UC1", brandingSettings = { channel = { title = "P" } } } } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
      H.json_response(200, { id = "PL1", snippet = { title = "Dubs" }, status = { privacyStatus = "public" } }),
      H.json_response(200, { id = "PL2", snippet = { title = "Drafts" }, status = { privacyStatus = "unlisted" } }),
    })
    local r, out, units = call("bootstrap", { file = file })
    assert.equal(151, units)
    assert.is_nil(r.result.isError)
    assert.equal(4, #calls)
    assert.same({ title = "P", description = "Lua talks in Vietnamese", keywords = '"lua talks" vietnamese', country = "VN", defaultLanguage = "vi" },
      H.shape(calls[2]).body.brandingSettings.channel)
    assert.same({ snippet = { title = "Dubs" }, status = { privacyStatus = "public" } }, H.shape(calls[3]).body)
    assert.is_nil(out.login)
    assert.equal("VN", out.channel.country)
    assert.same({ "PL1", "PL2" }, { out.playlists[1].id, out.playlists[2].id })
    assert.same({ category_id = "24", language = "vi", contains_synthetic_media = true, made_for_kids = false, playlist_id = "PL1" }, out.defaults)
    assert.same(out.defaults, defaults.load())
    assert.equal(config.defaults_path(), out.defaults_path)
  end)

  it("logs in first when the profile has no token", function()
    auth.status = function() return { authorized = false } end
    local logged = false
    auth.login = function() logged = true auth.status = function() return { authorized = true } end end
    H.fake_http({
      H.json_response(200, { items = { { id = "UC1", brandingSettings = {} } } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
      H.json_response(200, { id = "PL1", snippet = { title = "Dubs" } }),
      H.json_response(200, { id = "PL2", snippet = { title = "Drafts" } }),
    })
    local _, out = call("bootstrap", { file = file })
    assert.is_true(logged)
    assert.equal("done", out.login)
  end)

  it("dry_run sends only the reads and writes nothing", function()
    local calls = H.fake_http({ H.json_response(200, { items = { { id = "UC1", brandingSettings = {} } } }) })
    local _, out = call("bootstrap", { file = file, dry_run = true })
    assert.equal(1, #calls)
    assert.is_true(out.dry_run)
    assert.is_true(out.channel.dry_run)
    assert.is_true(out.playlists[1].dry_run)
    assert.equal("Dubs", out.defaults.playlist_id)
    assert.same({}, defaults.load())
  end)

  it("rejects a bad plan before touching anything", function()
    local function run(plan)
      local bad = H.tmpfile(json.encode(plan), ".json")
      local calls = H.fake_http({})
      local r, text = call("bootstrap", { file = bad })
      os.remove(bad)
      assert.is_true(r.result.isError)
      assert.equal(0, #calls)
      return text
    end
    assert.equal("defaults: unknown key nope",
      run({ channel = PLAN.channel, playlists = PLAN.playlists, defaults = { nope = 1 } }))
    assert.equal("title is required", run({ channel = PLAN.channel, playlists = { { title = "Dubs" }, { privacy = "public" } } }))
  end)
end)
