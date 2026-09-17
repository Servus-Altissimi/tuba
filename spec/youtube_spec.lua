local json = require("dkjson")
local H = require("spec.helper")
local http = require("tuba.http")
local auth = require("tuba.auth")
local youtube = require("tuba.youtube")

describe("youtube client", function()
  local real_request, real_token, real_sleep = http.request, auth.access_token, youtube.SLEEP
  local sleeps
  before_each(function()
    auth.access_token = function() return "tok" end
    sleeps = {}
    youtube.SLEEP = function(d) sleeps[#sleeps + 1] = d end
  end)
  after_each(function()
    http.request = real_request
    auth.access_token = real_token
    youtube.SLEEP = real_sleep
  end)

  describe("call", function()
    it("sends bearer auth and decodes JSON", function()
      local calls = H.fake_http({ H.json_response(200, { items = { { id = "1" } } }) })
      local data = youtube.call("GET", "/x", { part = "snippet", mine = "true" })
      assert.equal("1", data.items[1].id)
      assert.equal("GET", calls[1].method)
      assert.equal(youtube.API .. "/x?mine=true&part=snippet", calls[1].url)
      assert.equal("Bearer tok", calls[1].headers.authorization)
      assert.is_nil(calls[1].body)
    end)

    it("formats Google error payloads", function()
      H.fake_http({ H.json_response(403, { error = { code = 403, message = "Quota gone",
        errors = { { reason = "quotaExceeded" } } } }) })
      assert.error_matches(function() youtube.call("GET", "/x") end,
        "YouTube API 403 %(quotaExceeded%): Quota gone")
    end)

    it("surfaces transport errors", function()
      H.fake_http({ { err = "connection refused" } })
      assert.error_matches(function() youtube.call("GET", "/x") end, "connection refused")
    end)
  end)

  it("lists assignable categories only", function()
    local calls = H.fake_http({ H.json_response(200, { items = {
      { id = "1", snippet = { title = "Film", assignable = true } },
      { id = "31", snippet = { title = "Anime", assignable = false } },
    } }) })
    local cats = youtube.categories("DE", "de")
    assert.same({ { id = "1", title = "Film" } }, cats)
    assert.truthy(calls[1].url:find("regionCode=DE", 1, true))
    assert.truthy(calls[1].url:find("hl=de", 1, true))
  end)

  it("lists languages as code + name", function()
    H.fake_http({ H.json_response(200, { items = { { id = "pt-BR", snippet = { name = "Portuguese (Brazil)" } } } }) })
    assert.same({ { code = "pt-BR", name = "Portuguese (Brazil)" } }, youtube.languages())
  end)

  it("describes my channel", function()
    H.fake_http({ H.json_response(200, { items = { { id = "UC1", snippet = { title = "Me", customUrl = "@me" },
      statistics = { subscriberCount = "10", videoCount = "2", viewCount = "300" } } } }) })
    assert.same({ id = "UC1", title = "Me", custom_url = "@me", subscribers = 10, videos = 2, views = 300 },
      youtube.my_channel())
  end)

  it("errors when the account has no channel", function()
    H.fake_http({ H.json_response(200, { items = {} }) })
    assert.error_matches(function() youtube.my_channel() end, "No YouTube channel")
  end)

  describe("upload_video", function()
    local file
    before_each(function() file = H.tmpfile(("v"):rep(1000), ".mp4") end)
    after_each(function() os.remove(file) end)

    local body = { snippet = { title = "T" }, status = { privacyStatus = "private" } }
    local params = { part = "snippet,status", notifySubscribers = "false" }

    it("opens a resumable session then PUTs the bytes", function()
      local calls = H.fake_http({
        { status = 200, headers = { location = "https://up/session" }, body = "" },
        H.json_response(200, { id = "vid1", snippet = { title = "T" } }),
      })
      local res = youtube.upload_video(body, params, file)
      assert.equal("vid1", res.id)
      local post = calls[1]
      assert.equal("POST", post.method)
      assert.equal(youtube.UPLOAD .. "/videos?notifySubscribers=false&part=snippet%2Cstatus&uploadType=resumable", post.url)
      assert.equal("1000", post.headers["x-upload-content-length"])
      assert.same(body, json.decode(post.body))
      local put = calls[2]
      assert.equal("PUT", put.method)
      assert.equal("https://up/session", put.url)
      assert.equal("1000", put.headers["content-length"])
      assert.equal("video/*", put.headers["content-type"])
      assert.is_nil(put.headers["content-range"])
      assert.equal(1000, #put.body)
      assert.same({}, sleeps)
    end)

    it("streams the file in blocks", function()
      youtube.BLOCK = 300
      local chunks = {}
      H.fake_http({
        { status = 200, headers = { location = "https://up/s" }, body = "" },
        function(req) return H.json_response(200, { id = "v" }) end,
      })
      local real = http.request
      http.request = function(req)
        if req.source then
          local src = req.source
          req.source = function()
            local c = src()
            if c then chunks[#chunks + 1] = #c end
            return c
          end
        end
        return real(req)
      end
      youtube.upload_video(body, params, file)
      youtube.BLOCK = 256 * 1024
      assert.same({ 300, 300, 300, 100 }, chunks)
    end)

    it("resumes from the server offset after a 5xx", function()
      local calls = H.fake_http({
        { status = 200, headers = { location = "https://up/s" }, body = "" },
        { status = 503, headers = {}, body = "" },
        { status = 308, headers = { range = "bytes=0-599" }, body = "" },
        H.json_response(201, { id = "v2" }),
      })
      local res = youtube.upload_video(body, params, file)
      assert.equal("v2", res.id)
      assert.same({ 1 }, sleeps)
      local status = calls[3]
      assert.equal("0", status.headers["content-length"])
      assert.equal("bytes */1000", status.headers["content-range"])
      local resume = calls[4]
      assert.equal("bytes 600-999/1000", resume.headers["content-range"])
      assert.equal("400", resume.headers["content-length"])
      assert.equal(400, #resume.body)
    end)

    it("restarts from zero when the server has nothing", function()
      local calls = H.fake_http({
        { status = 200, headers = { location = "https://up/s" }, body = "" },
        { err = "closed" },
        { status = 308, headers = {}, body = "" },
        H.json_response(200, { id = "v3" }),
      })
      assert.equal("v3", youtube.upload_video(body, params, file).id)
      assert.is_nil(calls[4].headers["content-range"])
      assert.equal(1000, #calls[4].body)
    end)

    it("returns the video when the status probe says complete", function()
      H.fake_http({
        { status = 200, headers = { location = "https://up/s" }, body = "" },
        { err = "timeout" },
        H.json_response(200, { id = "v4" }),
      })
      assert.equal("v4", youtube.upload_video(body, params, file).id)
    end)

    it("does not retry 4xx", function()
      H.fake_http({
        { status = 200, headers = { location = "https://up/s" }, body = "" },
        H.json_response(400, { error = { message = "bad", errors = { { reason = "invalidRequest" } } } }),
      })
      assert.error_matches(function() youtube.upload_video(body, params, file) end, "YouTube API 400 %(invalidRequest%)")
      assert.same({}, sleeps)
    end)

    it("gives up after RETRIES attempts with backoff", function()
      local script = { { status = 200, headers = { location = "https://up/s" }, body = "" } }
      for _ = 1, youtube.RETRIES do
        script[#script + 1] = { status = 500, headers = {}, body = "boom" }
        script[#script + 1] = { status = 308, headers = {}, body = "" }
      end
      H.fake_http(script)
      assert.error_matches(function() youtube.upload_video(body, params, file) end,
        "Upload failed after " .. youtube.RETRIES .. " attempts")
      assert.same({ 1, 2, 4, 8 }, sleeps)
    end)

    it("fails on metadata rejection before sending bytes", function()
      local calls = H.fake_http({
        H.json_response(400, { error = { message = "Title too long" } }),
      })
      assert.error_matches(function() youtube.upload_video(body, params, file) end, "Title too long")
      assert.equal(1, #calls)
    end)

    it("fails when no session URL comes back", function()
      H.fake_http({ { status = 200, headers = {}, body = "" } })
      assert.error_matches(function() youtube.upload_video(body, params, file) end, "upload session")
    end)
  end)

  describe("set_thumbnail", function()
    it("posts the image with its mime type", function()
      local img = H.tmpfile("PNGDATA", ".PNG")
      local calls = H.fake_http({ H.json_response(200, { items = {} }) })
      youtube.set_thumbnail("vid", img)
      os.remove(img)
      assert.equal(youtube.UPLOAD .. "/thumbnails/set?uploadType=media&videoId=vid", calls[1].url)
      assert.equal("image/png", calls[1].headers["content-type"])
      assert.equal("PNGDATA", calls[1].body)
    end)

    it("rejects unknown types and big files", function()
      local bmp = H.tmpfile("x", ".bmp")
      assert.error_matches(function() youtube.set_thumbnail("v", bmp) end, "%.jpg, %.png or %.gif")
      os.remove(bmp)
      youtube.THUMBNAIL_MAX = 3
      local big = H.tmpfile("1234", ".jpg")
      assert.error_matches(function() youtube.set_thumbnail("v", big) end, "4 bytes")
      os.remove(big)
      youtube.THUMBNAIL_MAX = 2 * 1024 * 1024
    end)
  end)

  it("adds to a playlist", function()
    local calls = H.fake_http({ H.json_response(200, { id = "item" }) })
    youtube.add_to_playlist("PL9", "vid")
    assert.equal(youtube.API .. "/playlistItems?part=snippet", calls[1].url)
    assert.same({ snippet = { playlistId = "PL9", resourceId = { kind = "youtube#video", videoId = "vid" } } },
      json.decode(calls[1].body))
  end)
end)
