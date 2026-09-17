package = "tuba"
version = "0.1.0-1"
source = { url = "git+https://example.invalid/tuba.git" }
description = {
  summary = "YouTube uploads from the terminal and from an MCP client, in Lua",
  detailed = "MCP server (RocksMCP) and CLI for uploading videos to YouTube with their full metadata. Sends exactly what you give it.",
  license = "MIT",
}
dependencies = {
  "lua >= 5.4",
  "dkjson >= 2.5",
  "luasocket >= 3.0",
  "luasec >= 1.0",
  "rocksmcp >= 0.1.0",
}
build = {
  type = "builtin",
  modules = {
    ["tuba"] = "src/tuba/init.lua",
    ["tuba.auth"] = "src/tuba/auth.lua",
    ["tuba.cli"] = "src/tuba/cli.lua",
    ["tuba.config"] = "src/tuba/config.lua",
    ["tuba.http"] = "src/tuba/http.lua",
    ["tuba.tools"] = "src/tuba/tools.lua",
    ["tuba.video"] = "src/tuba/video.lua",
    ["tuba.youtube"] = "src/tuba/youtube.lua",
  },
  install = { bin = { tuba = "bin/tuba" } },
}
