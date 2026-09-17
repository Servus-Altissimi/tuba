-- the rockspec ships every module under src/tuba
describe("rockspec", function()
  it("lists every module under src/tuba", function()
    local env = {}
    local chunk = assert(loadfile("tuba-0.1.0-1.rockspec", "t", env))
    chunk()
    local listed = {}
    for name, path in pairs(env.build.modules) do listed[path] = name end
    local p = io.popen("ls src/tuba/*.lua")
    local files = {}
    for line in p:lines() do files[#files + 1] = line end
    p:close()
    assert.is_true(#files > 0)
    for _, path in ipairs(files) do
      local name = listed[path]
      assert.truthy(name, path .. " missing from the rockspec")
      local expected = path:match("^src/(.*)/init%.lua$") or path:match("^src/(.*)%.lua$")
      assert.equal((expected:gsub("/", ".")), name)
    end
    for path in pairs(listed) do
      assert.truthy(io.open(path, "r"), path .. " listed but absent")
    end
    assert.equal(env.version, "0.1.0-1")
    assert.equal(require("tuba.config").VERSION .. "-1", env.version)
  end)
end)
