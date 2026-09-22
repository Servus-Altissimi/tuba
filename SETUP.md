# Setup: tuba

Set this up for me. This is a Lua MCP server and command line tool for YouTube. Do the
following from the directory this file is in. Never print `client_secret.json` or
`youtube.token.json`, and never copy them into this directory.

## 1. Prerequisites

- Lua 5.4 as `lua5.4`, and luarocks. If Lua 5.4 has another name, change the first
  line of `bin/tuba`.
- A C compiler and the OpenSSL headers (`libssl-dev`, `openssl-devel` or `openssl`,
  depending on the system).
- Optional: `ffmpeg`, to check videos before they are uploaded.

## 2. Install the dependencies

```sh
luarocks --lua-version 5.4 --tree .rocks make --deps-only
```

They go in `.rocks` in this directory, so do not move or delete it afterwards.

## 3. Get an OAuth client

I have to do this part in the browser. Take me through it one step at a time, and
skip it if I already have the file:

1. In the Google Cloud console, pick or create a project and enable the **YouTube Data
   API v3** and the **YouTube Analytics API**.
2. Set up the OAuth consent screen, and add my Google account as a test user.
3. Create an OAuth client of type **Desktop app** and download its JSON.

Then move it into place:

```sh
mkdir -p ~/.config/tuba/default
mv DOWNLOADED_CLIENT.json ~/.config/tuba/default/client_secret.json
chmod 600 ~/.config/tuba/default/client_secret.json
```

## 4. Log in

```sh
bin/tuba auth
```

This opens a browser and waits up to five minutes. Tell me to pick the right channel on
the consent screen. For another channel, run it again with `--profile NAME`.

While the consent screen is in testing, Google ends a login after seven days. Tell me
that I can publish the app in the Cloud console to stop that.

## 5. Register the server

Add a stdio server named `tuba` to the config of the MCP client I use. The command is
the full path of `bin/tuba`, without arguments.

## 6. Verify

```sh
bin/tuba whoami
```

It should name my channel. Then restart the client and call `whoami` there too.

Do not upload or change anything to test the setup.
