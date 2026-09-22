# Notes for agents

To install tuba for someone, follow `SETUP.md`. This file is for changing it.

- A tool is one `srv:tool{}` in `src/tuba/tools.lua`. The terminal commands are made
  from the same definitions, so a tool needs no code of its own there.
- `http.lua` is the only file that touches the network. The tests replace its
  `request`, so they need no account. Never add a test that calls Google.
- Never add anything to a request that the caller did not give.
- Every tool that writes takes `dry_run` and returns the exact request. Send simple
  ones through `write` in `tools.lua`. Every delete also takes `confirm`.
- `videos.update` replaces each part it gets as a whole. Send only the parts that
  change, and copy their other fields from the fetched video.
- Validate everything before the first request, so that a bad argument never leaves a
  job half done.
- Set the quota cost of a new endpoint in `cost` in `youtube.lua`.
- Tokens and client secrets never appear in a result, an error or the ledger.
- A new module needs an entry in the rockspec, and a new tool needs a spec in
  `spec/tools` that checks its request and its cost.

Before you are done:

```sh
scripts/test.sh
```
