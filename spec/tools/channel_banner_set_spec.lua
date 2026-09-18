local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("channel_banner_set", function()
  local call = H.tools(before_each, after_each)
  local img
  before_each(function() img = H.tmpfile("PNGBYTES", ".png") end)
  after_each(function() os.remove(img) end)

  it("uploads the image then points brandingSettings at its url", function()
    local calls = H.fake_http({
      H.json_response(200, { url = "https://i/banner.png" }),
      H.json_response(200, { items = { { id = "UC1", brandingSettings = { channel = { title = "T" } } } } }),
      function(req) return H.json_response(200, H.shape(req).body) end,
    })
    local r, out, units = call("channel_banner_set", { file = img })
    assert.equal(101, units)
    assert.is_nil(r.result.isError)
    local up, get, put = H.shape(calls[1]), H.shape(calls[2]), H.shape(calls[3])
    assert.equal("POST", up.method)
    assert.equal(youtube.UPLOAD .. "/channelBanners/insert", up.url)
    assert.same({ uploadType = "media" }, up.query)
    assert.equal("image/png", calls[1].headers["content-type"])
    assert.equal("PNGBYTES", calls[1].body)
    assert.same({ mine = "true", part = "brandingSettings" }, get.query)
    assert.same({ id = "UC1", brandingSettings = { channel = { title = "T" }, image = { bannerExternalUrl = "https://i/banner.png" } } }, put.body)
    assert.same({ id = "UC1", banner_url = "https://i/banner.png",
      changes = { { field = "image.bannerExternalUrl", to = "https://i/banner.png" } } }, out)
  end)

  it("dry_run validates the file and describes both requests", function()
    local calls = H.fake_http({})
    local _, out = call("channel_banner_set", { file = img, dry_run = true })
    assert.equal(0, #calls)
    assert.equal("image/png", out.content_type)
    assert.equal(8, out.size)
    assert.equal("image.bannerExternalUrl", out.then_update.field)
    local bmp = H.tmpfile("x", ".bmp")
    local r, text = call("channel_banner_set", { file = bmp, dry_run = true })
    os.remove(bmp)
    assert.is_true(r.result.isError)
    assert.equal("Banner must be a .jpg, .png or .gif file: " .. bmp, text)
  end)
end)
