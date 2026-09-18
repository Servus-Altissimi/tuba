local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("video_delete", function()
  local call = H.tools(before_each, after_each)

  it("is refused without confirm and sends nothing", function()
    local calls = H.fake_http({})
    local r, text = call("video_delete", { ids = { "v1" } })
    assert.is_true(r.result.isError)
    assert.equal("video_delete needs confirm = true; a delete cannot be undone", text)
    r, text = call("video_delete", { ids = { "v1" }, confirm = false })
    assert.is_true(r.result.isError)
    assert.equal(0, #calls)
  end)

  it("DELETEs each id with confirm = true", function()
    local calls = H.fake_http({
      { status = 204, headers = {}, body = "" },
      { status = 204, headers = {}, body = "" },
    })
    local r, out, units = call("video_delete", { ids = { "v1", "v2" }, confirm = true })
    assert.equal(100, units)
    assert.is_nil(r.result.isError)
    assert.equal(2, #calls)
    for i, id in ipairs({ "v1", "v2" }) do
      local req = H.shape(calls[i])
      assert.equal("DELETE", req.method)
      assert.equal(youtube.API .. "/videos", req.url)
      assert.same({ id = id }, req.query)
      assert.is_nil(req.body)
    end
    assert.same({ deleted = { "v1", "v2" } }, out)
  end)

  it("reports the ids that failed and keeps going", function()
    H.fake_http({
      H.json_response(404, { error = { message = "Video not found", errors = { { reason = "videoNotFound" } } } }),
      { status = 204, headers = {}, body = "" },
    })
    local _, out = call("video_delete", { ids = { "gone", "v2" }, confirm = true })
    assert.same({ "v2" }, out.deleted)
    assert.same({ { id = "gone", error = "YouTube API 404 (videoNotFound): Video not found" } }, out.failed)
  end)

  it("dry_run lists the requests without confirm", function()
    local calls = H.fake_http({})
    local _, out = call("video_delete", { ids = { "v1", "v2" }, dry_run = true })
    assert.equal(0, #calls)
    assert.same({ dry_run = true, requests = {
      { method = "DELETE", path = "/videos", query = { id = "v1" } },
      { method = "DELETE", path = "/videos", query = { id = "v2" } },
    } }, out)
  end)

  it("needs ids", function()
    H.fake_http({})
    local r, text = call("video_delete", { confirm = true })
    assert.is_true(r.result.isError)
    assert.equal("ids must be a non-empty array of ids", text)
  end)
end)
