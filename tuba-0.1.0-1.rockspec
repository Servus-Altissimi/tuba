package = "tuba"
version = "0.1.0-1"
source = { url = "git+https://github.com/Servus-Altissimi/tuba.git" }
description = {
  summary = "YouTube from the terminal and from an MCP client, in Lua",
  detailed = "MCP server (RocksMCP) and CLI for YouTube: uploads with their full metadata, updates, listings, playlists and Analytics API reports. Sends exactly what you give it.",
  homepage = "https://github.com/Servus-Altissimi/tuba",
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
    ["tuba.analytics"] = "src/tuba/analytics.lua",
    ["tuba.auth"] = "src/tuba/auth.lua",
    ["tuba.check"] = "src/tuba/check.lua",
    ["tuba.cli"] = "src/tuba/cli.lua",
    ["tuba.config"] = "src/tuba/config.lua",
    ["tuba.defaults"] = "src/tuba/defaults.lua",
    ["tuba.http"] = "src/tuba/http.lua",
    ["tuba.ledger"] = "src/tuba/ledger.lua",
    ["tuba.tools"] = "src/tuba/tools.lua",
    ["tuba.util"] = "src/tuba/util.lua",
    ["tuba.video"] = "src/tuba/video.lua",
    ["tuba.youtube"] = "src/tuba/youtube.lua",
  },
  install = { bin = { tuba = "bin/tuba" } },
}
