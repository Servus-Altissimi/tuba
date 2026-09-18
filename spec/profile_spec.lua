local json = require("dkjson")
local H = require("spec.helper")
local http = require("tuba.http")
local config = require("tuba.config")
local auth = require("tuba.auth")
local cli = require("tuba.cli")

-- Two profiles, two temp directories, real token files: which one a call uses
-- is read off the bearer token it sends.
describe("profiles", function()
  local base, real_base, real_request, real_getenv, real_now, env
  local function token(name, expires_at)
    return json.encode({ access_token = "tok-" .. name, refresh_token = "r", expires_at = expires_at or 9000 })
  end
  before_each(function()
    base = H.tmpdir()
    real_base, real_request, real_getenv, real_now = config.base, http.request, os.getenv, auth.NOW
    config.base = function() return base end
    env = {}
    os.getenv = function(k)
      if env[k] ~= nil then return env[k] or nil end
      return real_getenv(k)
    end
    env.TUBA_DIR, env.TUBA_PROFILE = false, false
    auth.NOW = function() return 1000 end
    for _, name in ipairs({ "default", "a", "b" }) do
      config.mkdir(base .. "/" .. name)
      config.write_file(base .. "/" .. name .. "/youtube.token.json", token(name))
    end
    config.write_file(base .. "/default/client_secret.json", json.encode({ installed = { client_id = "cid", client_secret = "cs" } }))
    config.current = nil
  end)
  after_each(function()
    config.base, http.request, os.getenv, auth.NOW = real_base, real_request, real_getenv, real_now
    config.current = nil
    os.execute("rm -rf '" .. base .. "'")
  end)

  describe("config.dir", function()
    it("is base/default with nothing set", function()
      assert.equal(base .. "/default", config.dir())
      assert.equal("default", config.profile())
    end)

    it("follows TUBA_PROFILE, then TUBA_DIR, then the tool's profile", function()
      env.TUBA_PROFILE = "a"
      assert.equal(base .. "/a", config.dir())
      env.TUBA_DIR = "/elsewhere"
      assert.equal("/elsewhere", config.dir())
      config.current = "b"
      assert.equal(base .. "/b", config.dir())
      assert.equal(base .. "/b/defaults.json", config.defaults_path())
      assert.equal(base .. "/b/ledger.jsonl", config.ledger_path())
    end)

    it("lists the profile directories", function()
      config.write_file(base .. "/stray.txt", "")
      config.mkdir(base .. "/bad name")
      assert.same({ "a", "b", "default" }, config.profiles())
    end)

    it("rejects names that are not plain", function()
      assert.is_true(config.valid_profile("main"))
      assert.is_true(config.valid_profile("music-vi.2"))
      assert.is_false(config.valid_profile("../x"))
      assert.is_false(config.valid_profile(".hidden"))
      assert.is_false(config.valid_profile("a/b"))
      assert.is_false(config.valid_profile(""))
    end)
  end)

  describe("tools", function()
    local e
    before_each(function()
      e = require("tuba").server():engine()
      H.init(e)
    end)

    it("send the profile's own token and report its directory", function()
      local calls = H.fake_http({
        H.json_response(200, { items = { { id = "UCA", snippet = { title = "A" } } } }),
        H.json_response(200, { items = { { id = "UCB", snippet = { title = "B" } } } }),
      })
      local _, a = H.call(e, 2, "whoami", { profile = "a" })
      local _, b = H.call(e, 3, "whoami", { profile = "b" })
      assert.equal("Bearer tok-a", calls[1].headers.authorization)
      assert.equal("Bearer tok-b", calls[2].headers.authorization)
      assert.equal("a", a.profile)
      assert.equal(base .. "/a", a.dir)
      assert.equal("UCA", a.channel.id)
      assert.equal("UCB", b.channel.id)
      assert.is_nil(config.current)
    end)

    it("fall back to the environment profile and restore it after an error", function()
      env.TUBA_PROFILE = "b"
      H.fake_http({ H.json_response(500, { error = { message = "down" } }) })
      local r, text = H.call(e, 4, "channel", {})
      assert.is_true(r.result.isError)
      assert.equal("YouTube API 500: down", text)
      assert.is_nil(config.current)
      assert.equal("b", config.profile())
    end)

    it("refuse a profile name with a path in it", function()
      H.fake_http({})
      local r, text = H.call(e, 5, "channel", { profile = "../etc" })
      assert.is_true(r.result.isError)
      assert.equal("profile must be a plain name such as main", text)
    end)

    it("profiles lists every directory with its channel and token state", function()
      os.remove(base .. "/b/youtube.token.json")
      os.execute("ln -s a '" .. base .. "/link'")
      H.fake_http({
        H.json_response(200, { items = { { id = "UCA", snippet = { title = "A", customUrl = "@a" },
          statistics = { subscriberCount = "5", videoCount = "2" } } } }),
        H.json_response(401, { error = { message = "Invalid Credentials", errors = { { reason = "authError" } } } }),
      })
      local _, out = H.call(e, 6, "profiles", {})
      assert.equal(base, out.base)
      assert.same({
        { profile = "a", dir = base .. "/a", token_valid = true, channel_id = "UCA", title = "A", handle = "@a",
          subscribers = 5, videos = 2 },
        { profile = "b", dir = base .. "/b", token_valid = false, error = "no token; run tuba auth --profile b" },
        { profile = "default", dir = base .. "/default", token_valid = false,
          error = "YouTube API 401 (authError): Invalid Credentials" },
        { profile = "link", dir = base .. "/link", alias_of = "a" },
      }, out.profiles)
    end)
  end)

  describe("auth --profile", function()
    it("creates the directory and borrows the default client secret", function()
      config.current = "fresh"
      assert.equal(base .. "/fresh", auth.prepare_profile())
      assert.is_true(config.is_dir(base .. "/fresh"))
      assert.equal(config.read_file(base .. "/default/client_secret.json"), config.read_file(base .. "/fresh/client_secret.json"))
      local p = io.popen("stat -c %a '" .. base .. "/fresh/client_secret.json'")
      assert.equal("600", p:read("*l"))
      p:close()
    end)

    it("keeps a client secret the profile already has", function()
      config.current = "a"
      config.write_file(base .. "/a/client_secret.json", "{\"installed\":{\"client_id\":\"own\",\"client_secret\":\"x\"}}")
      auth.prepare_profile()
      assert.equal("own", auth.load_secret().client_id)
    end)

    it("logs the named profile in from the command line", function()
      local seen
      local real_login, real_channel = auth.login, require("tuba.youtube").my_channel
      auth.login = function() seen = config.dir() end
      require("tuba.youtube").my_channel = function() return { id = "UCB", title = "B" } end
      local outs = {}
      local code = cli.run({ "auth", "--profile", "b" }, function(s) outs[#outs + 1] = s end, function() end)
      auth.login, require("tuba.youtube").my_channel = real_login, real_channel
      assert.equal(0, code)
      assert.equal(base .. "/b", seen)
      assert.equal("Authorized b as B (UCB)\n", table.concat(outs))
      assert.is_nil(config.current)
    end)
  end)
end)
