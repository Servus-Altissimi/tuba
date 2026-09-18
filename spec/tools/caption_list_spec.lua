local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("caption_list", function()
  local call = H.tools(before_each, after_each)

  it("GETs the tracks of a video", function()
    local calls = H.fake_http({ H.json_response(200, { items = { { id = "c1", snippet = { language = "vi", name = "VN", trackKind = "standard",
      status = "serving", isDraft = false, lastUpdated = "2026-09-18T00:00:00Z" } } } }) })
    local _, out, units = call("caption_list", { video_id = "v1" })
    assert.equal(50, units)
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.API .. "/captions", req.url)
    assert.same({ videoId = "v1", part = "snippet" }, req.query)
    assert.is_nil(req.body)
    assert.same({ video_id = "v1", captions = { { id = "c1", language = "vi", name = "VN", kind = "standard", status = "serving",
      is_draft = false, last_updated = "2026-09-18T00:00:00Z" } } }, out)
  end)
end)
