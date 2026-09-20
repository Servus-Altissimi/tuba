local json = require("dkjson")
local H = require("spec.helper")
local http = require("tuba.http")
local config = require("tuba.config")
local auth = require("tuba.auth")

describe("auth", function()
  local real_request, real_dir, real_now = http.request, config.dir, auth.NOW
  local dir
  before_each(function()
    dir = H.tmpdir()
    H.use_dir(dir)
    auth.NOW = function() return 1000 end
  end)
  after_each(function()
    http.request = real_request
    config.dir = real_dir
    auth.NOW = real_now
    os.execute("rm -rf '" .. dir .. "'")
  end)

  local function write_secret(kind)
    config.write_file(config.client_secret_path(), json.encode({ [kind or "installed"] = {
      client_id = "cid", client_secret = "csec", token_uri = "https://t/token",
    } }))
  end

  describe("load_secret", function()
    it("explains what to do when missing", function()
      assert.error_matches(function() auth.load_secret() end, "No OAuth client at " .. dir)
    end)

    it("reads installed and web clients with defaults", function()
      write_secret("web")
      local s = auth.load_secret()
      assert.equal("cid", s.client_id)
      assert.equal("https://accounts.google.com/o/oauth2/auth", s.auth_uri)
      assert.equal("https://t/token", s.token_uri)
    end)

    it("rejects junk", function()
      config.write_file(config.client_secret_path(), "{}")
      assert.error_matches(function() auth.load_secret() end, "Unrecognized client secret")
    end)
  end)

  it("builds the consent URL with offline access and state", function()
    local u = auth.auth_url({ client_id = "cid", auth_uri = "https://a/auth" }, "http://127.0.0.1:1234", "st")
    assert.equal("https://a/auth?access_type=offline&client_id=cid&prompt=consent&redirect_uri=http%3A%2F%2F127.0.0.1%3A1234" ..
      "&response_type=code&scope=https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fyoutube.upload%20https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fyoutube&state=st", u)
  end)

  it("parses the loopback callback", function()
    assert.same({ state = "s", code = "4/abc", scope = "x y" },
      auth.parse_callback("GET /?state=s&code=4%2Fabc&scope=x+y HTTP/1.1"))
    assert.same({}, auth.parse_callback("GET / HTTP/1.1"))
    assert.is_nil(auth.parse_callback(nil))
  end)

  describe("tokens", function()
    it("reports not authorized without a token file, naming the directory", function()
      local st = auth.status()
      assert.is_false(st.authorized)
      assert.equal(dir, st.dir)
      assert.equal(dir .. "/youtube.token.json", st.token_path)
      assert.error_matches(function() auth.access_token() end, "Not authorized")
    end)

    it("round-trips through disk", function()
      auth.save_token({ access_token = "a", refresh_token = "r", expires_at = 5000 })
      local t = auth.load_token()
      assert.equal("a", t.access_token)
      assert.equal("r", t.refresh_token)
      local st = auth.status()
      assert.is_true(st.authorized)
      assert.equal(dir, st.dir)
      assert.equal(4000, st.access_token_expires_in)
    end)

    it("uses a fresh access token without touching the network", function()
      auth.save_token({ access_token = "a", refresh_token = "r", expires_at = 1061 })
      H.fake_http({})
      assert.equal("a", auth.access_token())
    end)

    it("refreshes an expiring token and keeps the refresh token", function()
      write_secret()
      auth.save_token({ access_token = "old", refresh_token = "r", expires_at = 1060, scope = "s" })
      local calls = H.fake_http({ H.json_response(200, { access_token = "new", expires_in = 100 }) })
      assert.equal("new", auth.access_token())
      assert.equal("https://t/token", calls[1].url)
      assert.equal("application/x-www-form-urlencoded", calls[1].headers["content-type"])
      assert.equal("client_id=cid&client_secret=csec&grant_type=refresh_token&refresh_token=r", calls[1].body)
      local saved = auth.load_token()
      assert.equal("new", saved.access_token)
      assert.equal("r", saved.refresh_token)
      assert.equal(1100, saved.expires_at)
      assert.equal("s", saved.scope)
    end)

    it("writes the refreshed token with mode 600", function()
      write_secret()
      auth.save_token({ access_token = "old", refresh_token = "r", expires_at = 0 })
      os.execute("chmod 644 '" .. config.token_path() .. "'")
      H.fake_http({ H.json_response(200, { access_token = "new", expires_in = 100 }) })
      auth.access_token()
      local p = io.popen("stat -c %a '" .. config.token_path() .. "'")
      local mode = p:read("*l")
      p:close()
      assert.equal("600", mode)
    end)

    it("keeps the old token when the new one cannot be written", function()
      auth.save_token({ access_token = "old", refresh_token = "r", expires_at = 5000 })
      local open = io.open
      io.open = function(p, mode)
        if mode ~= "wb" then return open(p, mode) end
        open(p, mode):close()
        return { write = function() return nil, "No space left on device" end, close = function() return true end }
      end
      local ok, err = pcall(auth.save_token, { access_token = "new", refresh_token = "r2", expires_at = 6000 })
      io.open = open
      assert.is_false(ok)
      assert.truthy(tostring(err):find("No space left", 1, true))
      assert.equal("r", auth.load_token().refresh_token)
      assert.is_false(config.exists(config.token_path() .. ".tmp"))
    end)

    it("asks for re-auth when the refresh is rejected", function()
      write_secret()
      auth.save_token({ access_token = "old", refresh_token = "r", expires_at = 0 })
      H.fake_http({ H.json_response(400, { error = "invalid_grant", error_description = "Token has been revoked" }) })
      assert.error_matches(function() auth.access_token() end, "Token has been revoked.*tuba auth")
    end)
  end)

  describe("exchange", function()
    local secret = { client_id = "cid", client_secret = "csec", token_uri = "https://t/token" }

    it("posts the code and returns a token with expiry", function()
      local calls = H.fake_http({ H.json_response(200, {
        access_token = "a", refresh_token = "r", expires_in = 3600, scope = "s", token_type = "Bearer" }) })
      local tok = auth.exchange(secret, "CODE", "http://127.0.0.1:9")
      assert.equal("client_id=cid&client_secret=csec&code=CODE&grant_type=authorization_code&redirect_uri=http%3A%2F%2F127.0.0.1%3A9",
        calls[1].body)
      assert.same({ access_token = "a", refresh_token = "r", expires_at = 4600, scope = "s", token_type = "Bearer" }, tok)
    end)

    it("refuses a reply without a refresh token", function()
      H.fake_http({ H.json_response(200, { access_token = "a", expires_in = 10 }) })
      assert.error_matches(function() auth.exchange(secret, "C", "r") end, "no refresh token")
    end)
  end)

  describe("login", function()
    local socket = require("socket")

    -- Drive the loopback flow from a second socket, no browser involved.
    -- Only connect + send inside announce (login has not accepted yet); the
    -- response is read once login returns.
    local pending
    local function visit(url, query)
      local port = url:match("redirect_uri=http%%3A%%2F%%2F127%.0%.0%.1%%3A(%d+)")
      local state = url:match("state=(%x+)")
      local c = assert(socket.connect("127.0.0.1", tonumber(port)))
      c:send("GET /?" .. query:gsub("STATE", state) .. " HTTP/1.1\r\nHost: x\r\n\r\n")
      pending = c
    end

    local function response_status()
      pending:settimeout(2)
      local status = pending:receive("*l")
      pending:close()
      return status
    end

    it("exchanges the code from the browser redirect and saves the token", function()
      write_secret()
      H.fake_http({ H.json_response(200, { access_token = "a", refresh_token = "r", expires_in = 10 }) })
      local opened
      local tok = auth.login({ announce = function(u)
        opened = u
        visit(u, "state=STATE&code=THECODE&scope=x")
      end })
      assert.equal("HTTP/1.1 200 OK", response_status())
      assert.truthy(opened:find("client_id=cid", 1, true))
      assert.equal("r", tok.refresh_token)
      assert.equal("a", auth.load_token().access_token)
    end)

    it("rejects a callback with the wrong state", function()
      write_secret()
      H.fake_http({})
      assert.error_matches(function()
        auth.login({ announce = function(u) visit(u, "state=nope&code=X") end })
      end, "State mismatch")
      assert.equal("HTTP/1.1 400 Bad Request", response_status())
      assert.is_nil(auth.load_token())
    end)

    it("reports a refused consent", function()
      write_secret()
      H.fake_http({})
      assert.error_matches(function()
        auth.login({ announce = function(u) visit(u, "error=access_denied&state=STATE") end })
      end, "Authorization refused: access_denied")
      response_status()
    end)

    it("times out when nobody comes back", function()
      write_secret()
      assert.error_matches(function()
        auth.login({ announce = function() end, timeout = 0.05 })
      end, "No authorization callback")
    end)
  end)
end)
