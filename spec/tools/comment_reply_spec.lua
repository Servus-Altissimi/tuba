local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("comment_reply", function()
  local call = H.tools(before_each, after_each)

  it("POSTs a comment with the parent id", function()
    local calls = H.fake_http({ H.json_response(200, { id = "r1", snippet = { parentId = "c1", textOriginal = "Thanks" } }) })
    local _, out = call("comment_reply", { comment_id = "c1", text = "Thanks" })
    local req = H.shape(calls[1])
    assert.equal("POST", req.method)
    assert.equal(youtube.API .. "/comments", req.url)
    assert.same({ part = "snippet" }, req.query)
    assert.same({ snippet = { parentId = "c1", textOriginal = "Thanks" } }, req.body)
    assert.same({ id = "r1", parent_id = "c1", text = "Thanks" }, out)
  end)

  it("dry_run returns the request", function()
    H.fake_http({})
    local _, out = call("comment_reply", { comment_id = "c1", text = "x", dry_run = true })
    assert.same({ dry_run = true, method = "POST", path = "/comments", query = { part = "snippet" },
      body = { snippet = { parentId = "c1", textOriginal = "x" } } }, out)
  end)
end)
