local H = require("spec.helper")
local youtube = require("tuba.youtube")

describe("playlist_create", function()
  local call = H.tools(before_each, after_each)

  it("POSTs snippet and status", function()
    local calls = H.fake_http({ H.json_response(200, { id = "PL1", snippet = { title = "Dubs" }, status = { privacyStatus = "public" } }) })
    local _, out = call("playlist_create", { title = "Dubs", description = "d", privacy = "public" })
    local req = H.shape(calls[1])
    assert.equal("POST", req.method)
    assert.equal(youtube.API .. "/playlists", req.url)
    assert.same({ part = "snippet,status" }, req.query)
    assert.same({ snippet = { title = "Dubs", description = "d" }, status = { privacyStatus = "public" } }, req.body)
    assert.same({ id = "PL1", title = "Dubs", privacy = "public", url = "https://www.youtube.com/playlist?list=PL1" }, out)
  end)

  it("defaults to public and dry_run returns the request", function()
    H.fake_http({})
    local _, out = call("playlist_create", { title = "Dubs", dry_run = true })
    assert.same({ dry_run = true, method = "POST", path = "/playlists", query = { part = "snippet,status" },
      body = { snippet = { title = "Dubs" }, status = { privacyStatus = "public" } } }, out)
  end)
end)
