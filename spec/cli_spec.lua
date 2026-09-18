local H = require("spec.helper")
local cli = require("tuba.cli")
local youtube = require("tuba.youtube")

describe("cli", function()
  local props = {
    title = { type = "string" }, dry_run = { type = "boolean" },
    tags = { type = "array", items = { type = "string" } }, n = { type = "integer" },
  }

  it("parses typed options with dashes", function()
    assert.same({ title = "a b", dry_run = true, tags = { "x", "y z" }, n = 3 },
      cli.parse(props, { "--title", "a b", "--dry-run", "true", "--tags", "x, y z", "--n", "3" }))
  end)

  it("rejects unknown or malformed options", function()
    assert.error_matches(function() cli.parse(props, { "--nope", "1" }) end, "unknown option %-%-nope")
    assert.error_matches(function() cli.parse(props, { "title" }) end, "unexpected argument")
    assert.error_matches(function() cli.parse(props, { "--title" }) end, "needs a value")
    assert.error_matches(function() cli.parse(props, { "--dry-run", "yes" }) end, "true or false")
    assert.error_matches(function() cli.parse(props, { "--n", "x" }) end, "expected a number")
  end)

  local function run(argv)
    local out, err = {}, {}
    local code = cli.run(argv, function(s) out[#out + 1] = s end, function(s) err[#err + 1] = s end)
    return code, table.concat(out), table.concat(err)
  end

  it("prints usage and tools", function()
    local code, out = run({ "--help" })
    assert.equal(0, code)
    assert.truthy(out:find("usage: tuba", 1, true))
    code, out = run({ "tools" })
    assert.equal(0, code)
    assert.truthy(out:find("--dry-run", 1, true))
  end)

  it("lists every tool with every flag", function()
    local code, out = run({ "tools" })
    assert.equal(0, code)
    local srv = require("tuba").server()
    local n = 0
    for name, tool in pairs(srv.registry.tools) do
      n = n + 1
      assert.truthy(out:find("\n" .. name .. "  ", 1, true) or out:find("^" .. name .. "  "), name)
      for key in pairs(tool.input.properties) do
        local flag = "--" .. key:gsub("_", "-") .. " "
        assert.truthy(out:find(flag, 1, true), name .. " " .. flag)
      end
    end
    assert.equal(#srv.registry.tool_order, n)
    assert.is_true(n >= 22)
  end)

  it("fails on unknown commands", function()
    local code, _, err = run({ "frobnicate" })
    assert.equal(2, code)
    assert.truthy(err:find("unknown command: frobnicate", 1, true))
  end)

  it("calls a tool and prints JSON", function()
    local file = H.tmpfile("v", ".mp4")
    local code, out = run({ "upload_video", "--file", file, "--title", "T", "--privacy", "private", "--dry-run", "true", "--skip-check", "true" })
    os.remove(file)
    assert.equal(0, code)
    assert.truthy(out:find('"privacyStatus":"private"', 1, true))
  end)

  it("prints tool errors to stderr with exit 1", function()
    local code, out, err = run({ "upload_video", "--title", "T" })
    assert.equal(1, code)
    assert.equal("", out)
    assert.equal("file is required\n", err)
  end)

  it("auth reports the channel", function()
    local auth = require("tuba.auth")
    local real_login, real_channel = auth.login, youtube.my_channel
    auth.login = function() end
    youtube.my_channel = function() return { id = "UC1", title = "Me" } end
    local code, out = run({ "auth" })
    auth.login, youtube.my_channel = real_login, real_channel
    assert.equal(0, code)
    assert.equal("Authorized default as Me (UC1)\n", out)
  end)
end)
