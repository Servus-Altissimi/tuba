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

mkdir -p ~/.config/tuba/default
cp ~/Downloads/client_secret_*.json ~/.config/tuba/default/client_secret.json
bin/tuba auth
```

`tuba auth` opens a browser, waits for consent and writes
`~/.config/tuba/default/youtube.token.json` (mode 600).

## Profiles

One channel is one profile: a directory `~/.config/tuba/<name>/` holding
`client_secret.json`, `youtube.token.json` and `defaults.json`. Every tool
takes `profile` (`--profile name` in the terminal); without it the profile is
`$TUBA_PROFILE`, else `default`. `$TUBA_DIR` names a profile directory
outright, for scripts that already set it.

```sh
bin/tuba auth --profile music     # borrows default/client_secret.json, asks Google, saves music/youtube.token.json
bin/tuba profiles                 # every profile with its channel and whether the token works
bin/tuba whoami --profile music
```

`defaults.json` in the profile holds upload defaults (`category_id`,
`language`, `contains_synthetic_media`, `made_for_kids`, `license`,
`embeddable`, `notify_subscribers`, `playlist_id`, `hashtags_tail`).
`upload_video` fills them in under the arguments you pass and `dry_run`
lists which fields came from there under `from_defaults`; `hashtags_tail` is
appended to the description. A channel whose every video is a synthetic voice sets `contains_synthetic_media` to `true` once and can never
upload unlabelled:

```sh
bin/tuba defaults_set --profile main --key contains_synthetic_media --value true
bin/tuba defaults_show --profile main
```

The Google consent screen is where a brand channel is picked. A second
channel on the same Google account is a separate profile with its own token;
the OAuth client is shared, so a new profile copies `client_secret.json`
from `default` when it has none. One MCP server serves every profile; the
client passes `profile` per call.

Register with Claude Code:

```sh
claude mcp add tuba -- /path/to/tuba/bin/tuba
```

## Tools

| Tool | Purpose | Quota |
|---|---|---|
| `upload_video` | Upload a file with title, description, tags, category, language, privacy, schedule, license, kids/synthetic flags, recording date, thumbnail, playlist, localizations, the profile's defaults under all of it. `dry_run` returns the exact request instead of sending it. After the upload it waits 5 s and reads the video once, only to confirm privacy and upload status; `contains_synthetic_media` and `made_for_kids` in the result are what was sent. | 1601 |
| `video_check` | Lint before uploading: ffprobe (1080p, vertical or square for a Short, under 180 s, audio, first frame not black), title/description/tag limits, hashtag counts, the first 40 title characters the feed shows. `ok = false` exits 1 in the terminal. `upload_video` runs it unless `skip_check`. | 0 |
| `defaults_show`, `defaults_set` | Read or set one of the profile's upload defaults | 0 |
| `video_update` | Change any of those fields on an existing video. Fetches the video, overwrites only what you pass, sends the rest back as it was. Tags you pass replace the list; tags you do not pass stay. `dry_run` returns the merged body and the changed fields. | 51 |
| `video_localize` | Translated title and description, one language as arguments or a JSON file of several; keeps the other languages; sets the default language when the video has none. `upload_video --localizations file.json` does it in the insert. | 51 |
| `caption_upload` | A caption track from an .srt or .vtt with timestamps; plain transcripts are refused (YouTube stopped timing them on 2024-04-12) | 400 |
| `caption_list`, `caption_delete` | The tracks of a video; delete one by id behind `confirm` | 50 |
| `comment_post`, `comment_reply` | A top-level comment on a video; a reply to a comment | 50 |
| `comment_list` | Threads with replies, newest first, all pages | 1 per 100 |
| `comment_moderate` | published, heldForReview or rejected on a comment under your video | 50 |
| `channel_update` | Description, keywords, country, default language; the rest of brandingSettings goes back untouched | 51 |
| `channel_banner_set` | Upload a banner image and point the channel at it | 100 |
| `playlist_create` | A new playlist | 50 |
| `bootstrap` | Fresh channel to ready from one JSON: login if needed, channel_update, playlists, defaults.json | 51 + 50 each |
| `video_delete` | Delete videos by id. Needs `confirm = true`. | 50 each |
| `thumbnail_set` | Set a custom thumbnail from a .jpg/.png/.gif under 2 MB | 50 |
| `playlist_add` | Append a video to a playlist | 50 |
| `playlist_item_delete` | Remove a playlist item by its item id. Needs `confirm = true`. | 50 |
| `channel` | The authorized channel: id, handle, counts, uploads playlist id | 1 |
| `video_list` | Metadata, status and statistics for any number of video ids. Two gaps in the API: tags read within about a minute of an insert come back empty, and `contains_synthetic_media` and `made_for_kids` are not returned reliably. | 1 per 50 |
| `playlist_items` | Every item of a playlist, all pages | 1 per 50 |
| `my_videos` | Every video on the channel, newest first, in one call | 1 + 2 per 50 |
| `search` | search.list: query, published after, duration class, order; `stats` adds views, likes, duration. Honours `published_after`, which yt-dlp search cannot. | 100 |
| `video_categories` | Assignable category ids for a region | 1 |
| `languages` | BCP-47 codes YouTube accepts | 1 |
| `analytics_report` | Any YouTube Analytics query: metrics, dimensions, filters, sort, max_results | 0 |
| `analytics_videos` | Views, engaged views, `stayed_ratio` (engagedViews / views), average view percentage and duration, likes per video, most viewed first | 0 |
| `analytics_daily` | Views, engaged views, `stayed_ratio`, minutes watched, subscribers gained per day, channel or one video | 0 |
| `analytics_traffic` | Views and engaged views per traffic source type, channel or one video; with `source`, the detail behind one type (search terms, channels, sounds). The API has no detail for SHORTS. | 0 |
| `analytics_retention` | Audience watch ratio over the length of one video | 0 |
| `analytics_shorts` | One Short's last N days in one table: per day views, engaged views, `stayed_ratio`, average view percentage and duration, likes, shares, comments; totals; views per traffic source and `shorts_share` | 0 |
| `whoami` | Token status, the profile and its directory, the channel | 1 |
| `authorize` | The OAuth login for the profile, from inside the MCP client | 0 |
| `profiles` | Every profile with its channel and token state | 1 each |
| `ledger` | What the profile sent: one line per write with time, tool, id, title, quota units and a hash of the arguments; `all` adds the reads that cost quota | 0 |
| `quota` | Today's quota use summed from the ledger over the Pacific-time day YouTube resets on | 0 |

Only fields you pass are sent. `privacy` is required on upload so nothing
goes public by accident. `publish_at` needs `privacy = private`.
`made_for_kids` left out means the channel default applies. Every write tool
takes `dry_run`; every delete takes `confirm`.

Quota is the YouTube Data API's, 10,000 units a day for a fresh project.
Analytics queries do not count against it. Every result carries
`quota_units`, what that call cost; every call that cost quota or changed
something is appended to `<profile>/ledger.jsonl` (writes with id, title and
an FNV-1a 64 hash of the canonical JSON of the arguments), and `quota` sums
the current Pacific day from it. A dry run costs nothing and is not recorded. Analytics days are Pacific time
and the data lags two to three days; every analytics result carries that
note. `engagedViews` is YouTube's "stayed to watch past the initial seconds";
`stayed_ratio` divides it by views.


## Terminal

Every tool is also a subcommand:

```sh
bin/tuba upload_video --file talk.mp4 --title "Talk" --privacy unlisted \
  --tags "lua,mcp" --language en --category-id 28 --dry-run true
bin/tuba video_check --file short.mp4 --title "a title that keeps going well past what the feed shows #lua"
bin/tuba my_videos
bin/tuba video_update --video-id dQw4w9WgXcQ --title "New title" --dry-run true
bin/tuba analytics_traffic --start-date 2026-09-01 --end-date 2026-09-14 --video-id dQw4w9WgXcQ
bin/tuba analytics_shorts --video-id dQw4w9WgXcQ --days 3
bin/tuba bootstrap --profile new --file channel.json --dry-run true
bin/tuba video_delete --ids a,b --confirm true
bin/tuba whoami
bin/tuba tools
```

## Not in the Data API

Studio or the app only, as of 2026-09: Collabs (tagging co-channels), the
related-video link on a Short, replying to a comment with a Short, pinning
or hearting comments, the auto-dubbing toggle and dubbed audio tracks, Hype,
Community posts, reading back the altered-content label (`video_list` never
gets `containsSyntheticMedia` back; `upload_video` reports what it sent),
trending sounds from the sound library, and a traffic-source breakdown of
SHORTS (`insightTrafficSourceDetail` covers search, channels, sounds and the
rest, not the feed). Everything else on a channel the API can do and a tool
above does.

## Development

```sh
luarocks --lua-version 5.4 --tree .rocks install busted
scripts/test.sh
```

Tests never touch the network; `tuba.http.request` is the one seam. The
lint spec makes one-second clips with ffmpeg and skips when it is missing.
Every tool has a spec under `spec/tools/` that asserts the request it sends
field by field and the quota it costs.

MIT.
