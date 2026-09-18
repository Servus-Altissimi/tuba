local H = require("spec.helper")
local youtube = require("tuba.youtube")

local function fetched()
  return { id = "UC1", brandingSettings = {
    channel = { title = "Music", description = "Old", keywords = "a b", country = "US", defaultLanguage = "en", unsubscribedTrailer = "x" },
    image = { bannerExternalUrl = "https://i/old.png" },
  } }
end

describe("channel_update", function()
  local call = H.tools(before_each, after_each)

  it("GETs brandingSettings and PUTs them back whole with the given fields changed", function()
    local calls = H.fake_http({
      H.json_response(200, { items = { fetched() } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local r, out, units = call("channel_update", { description = "New", country = "VN", language = "vi" })
    assert.equal(51, units)
    assert.is_nil(r.result.isError)
    local get, put = H.shape(calls[1]), H.shape(calls[2])
    assert.equal("GET", get.method)
    assert.equal(youtube.API .. "/channels", get.url)
    assert.same({ mine = "true", part = "brandingSettings" }, get.query)
    assert.equal("PUT", put.method)
    assert.equal(youtube.API .. "/channels", put.url)
    assert.same({ part = "brandingSettings" }, put.query)
    assert.same({ id = "UC1", brandingSettings = {
      channel = { title = "Music", description = "New", keywords = "a b", country = "VN", defaultLanguage = "vi", unsubscribedTrailer = "x" },
      image = { bannerExternalUrl = "https://i/old.png" },
    } }, put.body)
    assert.same({ id = "UC1", description = "New", keywords = "a b", country = "VN", language = "vi", changes = {
      { field = "channel.country", from = "US", to = "VN" },
      { field = "channel.defaultLanguage", from = "en", to = "vi" },
      { field = "channel.description", from = "Old", to = "New" },
    } }, out)
  end)

  it("dry_run returns the body and diff without a PUT", function()
    local calls = H.fake_http({ H.json_response(200, { items = { fetched() } }) })
    local _, out = call("channel_update", { keywords = '"lua talks" vietnamese', dry_run = true })
    assert.equal(1, #calls)
    assert.is_true(out.dry_run)
    assert.equal("PUT", out.method)
    assert.equal('"lua talks" vietnamese', out.body.brandingSettings.channel.keywords)
    assert.same({ { field = "channel.keywords", from = "a b", to = '"lua talks" vietnamese' } }, out.changes)
  end)
end)
