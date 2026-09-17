# tuba

YouTube from the terminal and from an MCP client, in Lua, on
[RocksMCP](../rocksmcp). Uploads, updates, listings, playlists, analytics.

It sends exactly what you give it. No tag, no tracking, no surprise in the
metadata. Every request body is printable before it goes out.

Uploads (with every metadata field videos.insert takes), metadata updates
that keep what you did not touch, deletes behind a confirm, thumbnails,
playlists, channel and video listings, YouTube Analytics reports, category
and language lookups, OAuth login.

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

| Tool | Purpose | Quota |
|---|---|---|
| `upload_video` | Upload a file with title, description, tags, category, language, privacy, schedule, license, kids/synthetic flags, recording date, thumbnail, playlist. `dry_run` returns the exact request instead of sending it. | 1600 |
| `video_update` | Change any of those fields on an existing video. Fetches the video, overwrites only what you pass, sends the rest back as it was. Tags you pass replace the list; tags you do not pass stay. `dry_run` returns the merged body and the changed fields. | 51 |
| `video_delete` | Delete videos by id. Needs `confirm = true`. | 50 each |
| `thumbnail_set` | Set a custom thumbnail from a .jpg/.png/.gif under 2 MB | 50 |
| `playlist_add` | Append a video to a playlist | 50 |
| `playlist_item_delete` | Remove a playlist item by its item id. Needs `confirm = true`. | 50 |
| `channel` | The authorized channel: id, handle, counts, uploads playlist id | 1 |
| `video_list` | Metadata, status and statistics for any number of video ids | 1 per 50 |
| `playlist_items` | Every item of a playlist, all pages | 1 per 50 |
| `my_videos` | Every video on the channel, newest first, in one call | 1 + 2 per 50 |
| `video_categories` | Assignable category ids for a region | 1 |
| `languages` | BCP-47 codes YouTube accepts | 1 |
| `analytics_report` | Any YouTube Analytics query: metrics, dimensions, filters, sort, max_results | 0 |
| `analytics_videos` | Views, average view percentage and duration, likes per video, most viewed first | 0 |
| `analytics_daily` | Views, minutes watched, subscribers gained per day, channel or one video | 0 |
| `analytics_traffic` | Views per traffic source type, channel or one video | 0 |
| `analytics_retention` | Audience watch ratio over the length of one video | 0 |
| `whoami` | Token status, the credentials directory and the channel | 1 |
| `authorize` | The OAuth login, from inside the MCP client | 0 |

Only fields you pass are sent. `privacy` is required on upload so nothing
goes public by accident. `publish_at` needs `privacy = private`.
`made_for_kids` left out means the channel default applies. Every write tool
takes `dry_run`; every delete takes `confirm`.

Quota is the YouTube Data API's, 10,000 units a day for a fresh project.
Analytics queries do not count against it. Analytics days are Pacific time
and the data lags two to three days.

Two channels: register the server twice with a different `TUBA_DIR` each,
and `whoami` tells you which one you are talking to:

```sh
claude mcp add tuba-second -e TUBA_DIR=$HOME/.config/tuba-second -- /path/to/tuba/bin/tuba
```

## Terminal

Every tool is also a subcommand:

```sh
bin/tuba upload_video --file talk.mp4 --title "Talk" --privacy unlisted \
  --tags "lua,mcp" --language en --category-id 28 --dry-run true
bin/tuba my_videos
bin/tuba video_update --video-id dQw4w9WgXcQ --title "New title" --dry-run true
bin/tuba analytics_traffic --start-date 2026-09-01 --end-date 2026-09-14 --video-id dQw4w9WgXcQ
bin/tuba video_delete --ids a,b --confirm true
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
