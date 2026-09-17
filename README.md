# tuba

YouTube from the terminal and from an MCP client, in Lua, on
[RocksMCP](../rocksmcp). Uploads, updates, listings, playlists, analytics.

It sends exactly what you give it. No tag, no tracking, no surprise in the
metadata. Every request body is printable before it goes out.

Today: uploads (with every metadata field videos.insert takes), thumbnails,
playlist add, category and language lookups, OAuth login.

## Requirements

- Lua 5.4, luarocks, OpenSSL headers (for luasec)
- A Google Cloud project with **YouTube Data API v3** enabled and an OAuth
  client of type **Desktop app**. Download its JSON as `client_secret.json`.

## Install

```sh
git clone <repo> tuba && cd tuba
luarocks --lua-version 5.4 --tree .rocks install dkjson
luarocks --lua-version 5.4 --tree .rocks install luasocket
luarocks --lua-version 5.4 --tree .rocks install luasec
(cd ../rocksmcp && luarocks --lua-version 5.4 --tree ../tuba/.rocks make)

mkdir -p ~/.config/tuba
cp ~/Downloads/client_secret_*.json ~/.config/tuba/client_secret.json
bin/tuba auth
```

`tuba auth` opens a browser, waits for consent and writes
`~/.config/tuba/youtube.token.json` (mode 600). Set `TUBA_DIR` to keep both
files somewhere else.

Register with Claude Code:

```sh
claude mcp add tuba -- /path/to/tuba/bin/tuba
```

## Tools

| Tool | Purpose |
|---|---|
| `upload_video` | Upload a file with title, description, tags, category, language, privacy, schedule, license, kids/synthetic flags, recording date, thumbnail, playlist. `dry_run` returns the exact request instead of sending it. |
| `video_categories` | Assignable category ids for a region |
| `languages` | BCP-47 codes YouTube accepts |
| `whoami` | Token status and the channel uploads go to |
| `authorize` | The OAuth login, from inside the MCP client |

Only fields you pass are sent. `privacy` is required so nothing goes public
by accident. `publish_at` needs `privacy = private`. `made_for_kids` left out
means the channel default applies.

An upload costs 1600 of the 10,000 daily quota units a fresh project gets.

## Terminal

Every tool is also a subcommand:

```sh
bin/tuba upload_video --file talk.mp4 --title "Talk" --privacy unlisted \
  --tags "lua,mcp" --language en --category-id 28 --dry-run true
bin/tuba video_categories --region DE
bin/tuba whoami
bin/tuba tools
```

## Development

```sh
luarocks --lua-version 5.4 --tree .rocks install busted
scripts/test.sh
```

Tests never touch the network; `tuba.http.request` is the one seam.

MIT.
