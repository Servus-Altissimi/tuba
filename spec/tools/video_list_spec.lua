local H = require("spec.helper")
local youtube = require("tuba.youtube")

local function resource(id, extra)
  local v = {
    id = id,
    snippet = { publishedAt = "2026-09-01T00:00:00Z", title = "T" .. id, description = "d", tags = { "a", "b" },
      categoryId = "24", defaultLanguage = "en", defaultAudioLanguage = "vi" },
    status = { privacyStatus = "public", publishAt = "2026-09-02T00:00:00Z", uploadStatus = "processed",
      containsSyntheticMedia = true, selfDeclaredMadeForKids = false, license = "youtube",
      embeddable = true, publicStatsViewable = false },
    statistics = { viewCount = "12", likeCount = "3", commentCount = "0" },
    contentDetails = { duration = "PT1M2S", definition = "hd" },
  }
  for k, x in pairs(extra or {}) do v[k] = x end
  return v
end

describe("video_list", function()
  local call = H.tools(before_each, after_each)

  it("requests every part and flattens each video", function()
    local calls = H.fake_http({ H.json_response(200, { items = { resource("v1") } }) })
    local _, out, units = call("video_list", { ids = { "v1" } })
    assert.equal(1, units)
    local req = H.shape(calls[1])
    assert.equal("GET", req.method)
    assert.equal(youtube.API .. "/videos", req.url)
    assert.same({ id = "v1", part = "snippet,status,statistics,contentDetails" }, req.query)
    assert.is_nil(req.body)
    assert.same({ videos = { {
      id = "v1", url = "https://youtu.be/v1", published_at = "2026-09-01T00:00:00Z", title = "Tv1",
      description = "d", tags = { "a", "b" }, category_id = "24", language = "en", audio_language = "vi",
      privacy = "public", publish_at = "2026-09-02T00:00:00Z", upload_status = "processed",
      contains_synthetic_media = true, made_for_kids = false, license = "youtube", embeddable = true,
      public_stats_viewable = false, views = 12, likes = 3, comments = 0, duration = "PT1M2S", definition = "hd",
    } } }, out)
  end)

  it("batches more than 50 ids, keeps the order given and names the missing", function()
    local ids = {}
    for i = 1, 60 do ids[i] = "v" .. i end
    local calls = H.fake_http({
      function(req)
        local items = {}
        for id in H.shape(req).query.id:gmatch("[^,]+") do
          if id ~= "v7" then items[#items + 1] = resource(id) end
        end
        table.sort(items, function(a, b) return a.id > b.id end)
        return H.json_response(200, { items = items })
      end,
      H.json_response(200, { items = { resource("v60"), resource("v51") } }),
    })
    local _, out = call("video_list", { ids = ids })
    assert.equal(2, #calls)
    local first, second = H.shape(calls[1]).query.id, H.shape(calls[2]).query.id
    assert.equal(50, select(2, first:gsub(",", ",")) + 1)
    assert.truthy(first:find("^v1,v2,"))
    assert.equal("v51,v52,v53,v54,v55,v56,v57,v58,v59,v60", second)
    assert.equal(51, #out.videos)
    assert.equal("v1", out.videos[1].id)
    assert.equal("v6", out.videos[6].id)
    assert.equal("v8", out.videos[7].id)
    assert.equal("v51", out.videos[50].id)
    assert.equal("v60", out.videos[51].id)
    assert.same({ "v7", "v52", "v53", "v54", "v55", "v56", "v57", "v58", "v59" }, out.missing)
  end)

  it("needs at least one id", function()
    H.fake_http({})
    local r, text = call("video_list", { ids = {} })
    assert.is_true(r.result.isError)
    assert.equal("ids must be a non-empty array of ids", text)
  end)
end)
