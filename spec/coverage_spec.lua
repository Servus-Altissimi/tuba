-- every tool is exercised by name in some spec
describe("spec coverage", function()
  it("names every registered tool in a spec", function()
    local srv = require("tuba").server()
    local p = io.popen("cat spec/*_spec.lua spec/tools/*_spec.lua")
    local all = p:read("a")
    p:close()
    for _, name in ipairs(srv.registry.tool_order) do
      assert.truthy(all:find('"' .. name .. '"', 1, true), name .. " has no spec")
    end
  end)
end)
