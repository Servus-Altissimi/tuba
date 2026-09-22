# tuba

YouTube from the terminal and from an MCP client, in Lua, on
[RocksMCP](https://github.com/Servus-Altissimi/rocksmcp).

Upload videos with all their metadata, change them later, manage captions,
comments and playlists, and read your analytics, for one channel or several.

It sends exactly what you give it. It adds no tags, links or tracking of its own,
and `dry_run` shows you every request before it goes out.

## Install

You need Lua 5.4, luarocks, the OpenSSL headers, and a Google OAuth client.
[`SETUP.md`](SETUP.md) explains how to get one, and an agent can follow it for
you. With `ffmpeg` installed, tuba also checks videos before it uploads them.

```sh
git clone https://github.com/Servus-Altissimi/tuba.git
cd tuba
luarocks --lua-version 5.4 --tree .rocks make --deps-only

mkdir -p ~/.config/tuba/default
mv ~/Downloads/client_secret_*.json ~/.config/tuba/default/client_secret.json
bin/tuba auth
```

`tuba auth` opens a browser and keeps the login in
`~/.config/tuba/default/youtube.token.json`, which only you can read.

To use it from Claude Code:

```sh
claude mcp add --scope user tuba -- "$PWD/bin/tuba"
```

## Terminal

Every tool is also a command:

```sh
bin/tuba upload_video --file talk.mp4 --title "Talk" --privacy unlisted \
  --tags "lua,mcp" --language en --category-id 28 --dry-run true
bin/tuba video_update --video-id VIDEO_ID --title "New title"
bin/tuba analytics_traffic --start-date 2026-09-01 --end-date 2026-09-14
bin/tuba tools
```

## Channels

Each channel is a profile, a directory in `~/.config/tuba`. Every tool takes
`profile`, and uses `default` or `$TUBA_PROFILE` without it.

```sh
bin/tuba auth --profile music
bin/tuba profiles
```

A new profile borrows the OAuth client of `default`. You pick the channel on
Google's consent screen, so two channels on one Google account are two profiles.

A profile can also hold upload defaults, which fill in whatever you leave out:

```sh
bin/tuba defaults_set --profile music --key contains_synthetic_media --value true
```

The keys are `category_id`, `language`, `contains_synthetic_media`,
`made_for_kids`, `license`, `embeddable`, `notify_subscribers`, `playlist_id` and
`hashtags_tail`, which is added to the end of the description.

## Tools

| Tool | | Quota |
|---|---|---|
| `upload_video` | Upload with metadata, thumbnail, playlist and translations | 1601 |
| `video_check` | Check a file, title and tags before uploading | 0 |
| `video_update` | Change only the fields you give | 51 |
| `video_localize` | Translated titles and descriptions | 51 |
| `video_delete` | Delete videos | 50 each |
| `video_list`, `my_videos` | Metadata, status and statistics | 1 per 50 |
| `thumbnail_set` | Custom thumbnail | 50 |
| `caption_upload`, `caption_list`, `caption_delete` | Subtitles, as .srt or .vtt | 400, 50, 50 |
| `comment_list` | All comments with their replies | 1 per 100 |
| `comment_post`, `comment_reply`, `comment_moderate` | Write and moderate comments | 50 |
| `playlist_create`, `playlist_add`, `playlist_item_delete` | Playlists | 50 |
| `playlist_items` | What is in a playlist | 1 per 50 |
| `channel`, `channel_update`, `channel_banner_set` | The channel and its branding | 1, 51, 101 |
| `bootstrap` | Set up a new channel from one JSON file | 51, and 50 per playlist |
| `search` | Search all of YouTube | 100 |
| `video_categories`, `languages` | The ids and codes YouTube accepts | 1 |
| `analytics_videos`, `analytics_daily`, `analytics_traffic` | Views per video, day and source | 0 |
| `analytics_retention`, `analytics_shorts` | How long people watch, and how a Short is doing | 0 |
| `analytics_report` | Any other Analytics query | 0 |
| `defaults_show`, `defaults_set` | Upload defaults | 0 |
| `whoami`, `authorize`, `profiles` | Logins and channels | 1 per channel |
| `ledger`, `quota` | What was sent, and what is left today | 0 |

Google gives a new project 10,000 units a day.

## Good to know

- An upload needs `privacy`, so nothing goes public by accident. Deletes need
  `confirm`.
- `upload_video` runs `video_check` first and refuses a file with problems, such as
  no sound or a black first frame. `skip_check` turns that off.
- YouTube does not reliably tell which videos carry the altered-content label. If you
  change the status of a labelled video, pass `contains_synthetic_media` again.
- Tags are missing from what YouTube returns for about a minute after an upload. Wait
  that long before you update a new video, or its tags are lost.
- Analytics days are in Pacific time, and the numbers lag two to three days.
- `stayed_ratio` is the share of views that lasted past the first seconds.

YouTube has no API for pinning or hearting comments, community posts, collabs,
related videos on Shorts, or dubbed audio.

## Development

```sh
luarocks --lua-version 5.4 --tree .rocks install busted
scripts/test.sh
```

The tests never touch the network.
