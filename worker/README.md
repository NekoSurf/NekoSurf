# NekoSurf's poll server

The polls at the top of the Boards tab come from this Cloudflare Worker,
with the polls and votes in a D1 database (`schema.sql`). The app
(`lib/home/polls.dart`) asks for the poll running now and sends votes; it
sends only a random number made for the install (one vote each, which can be
changed until the poll ends) and the answer. The privacy policy says so,
under "NekoSurf's poll server": keep it true when this changes.

- `src/polls.js`: everything, as `handle(request, env)`; `src/index.js` is
  the Worker around it.
- `test/`: run with `node --test 'test/*.test.js'` (Node 24, for its own
  SQLite). CI runs them in Checks.

## Setting it up, once

```sh
cd worker
npm install
npx wrangler login
npx wrangler d1 create nekosurf-polls   # put its database_id in wrangler.toml
npx wrangler d1 execute nekosurf-polls --remote --file schema.sql
npx wrangler secret put ADMIN_TOKEN      # a long random password, kept safe
npx wrangler deploy
```

`wrangler deploy` prints the Worker's address
(`https://nekosurf-polls.<account>.workers.dev`); it's `pollsServer` in
`lib/home/polls.dart`.

## Running a poll

Start one (or change it) with a PUT, as JSON. `options` are 2 to 20, each with
an `id` and a `title`, and a picture if you like: `image`, a PNG in
`public/polls/` (served by the Worker, so `npx wrangler deploy` after adding
one; about 256 pixels square, with its corners rounded off), or `icon`, an
app icon's id (`AppIcon` in `lib/settings/app_icon.dart`), for its picture
in the app. When every option has one, the app shows them as icons. `starts`
is optional (now); `ends` isn't.

```sh
curl -X PUT "$POLLS/v1/admin/polls/tabs-2027-01" \
  -H "Authorization: Bearer $ADMIN_TOKEN" -H 'content-type: application/json' \
  -d '{"question": "Which tab should NekoSurf open on?",
       "ends": "2027-01-15T20:00:00Z",
       "options": [
         {"id": "boards", "title": "Boards"},
         {"id": "bookmarks", "title": "Bookmarks"},
         {"id": "saved", "title": "Saved"}]}'
```

- Results, with the votes each day (`days`), to spot a flood: `curl "$POLLS/v1/admin/polls/icon-2026-12" -H "Authorization: Bearer $ADMIN_TOKEN"`
- End it now: the same address with `/end`, as a POST.

An install's id is made up by the app, so a script could vote with many:
the server trusts the voters, keeping nothing about where a vote came from.
Watch `days` for sudden jumps.

The app shows the poll that started last and hasn't ended, or else, for three
days, the one that ended last, with its results. An option with an `icon` the
installed app doesn't know shows the standard icon: for anything new, use an
`image`, which every version of the app can show.

## Trying it on this Mac

```sh
npx wrangler d1 execute nekosurf-polls --local --file schema.sql
echo 'ADMIN_TOKEN=local-test-token' > .dev.vars
npx wrangler dev --ip 127.0.0.1 --port 8787
```

and build the app with `--dart-define=POLLS_SERVER=http://127.0.0.1:8787`
(the iOS simulator reaches the Mac at 127.0.0.1).
