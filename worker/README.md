# NekoSurf's poll server

The polls at the top of the Boards tab come from this Cloudflare Worker,
with the polls and votes in a D1 database (`schema.sql`). The app
(`lib/home/polls.dart`) asks for the poll running now and sends votes; it
sends only a random number made for the install (one vote each, which can be
changed until the poll ends) and the answer, picked or written. The privacy policy says so,
under "NekoSurf's poll server": keep it true when this changes.

- `src/polls.js`: everything, as `handle(request, env)`; `src/index.js` is
  the Worker around it.
- `public/admin.html`: the page for running polls, at `/admin`;
  `public/_headers` keeps it out of other sites' frames.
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

The easy way is the page at `https://nekosurf-polls.<account>.workers.dev/admin`:
sign in with the `ADMIN_TOKEN` (kept in that browser only), then start,
change, end or delete polls, and see their results and votes each day. It
shows each poll as the app will. Without the token the page can do nothing.
Its list of app icons is `AppIcon`'s, which a test checks.

Or with curl: start one (or change it) with a PUT, as JSON. `options` are 2 to 20, each with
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

To ask something people answer in their own words, like "Which features are you
missing?", pick "In their own words" on the page, or send `"text": true` in
place of `options`. The answers show only on the admin page (or with the curl
for results, as `answers`), never in the app, but for someone's own. Apps from
before this kind of poll existed aren't offered it (they don't send `text=1`)
and show the latest poll with options instead, if one runs. Once it ends, the
app stops showing it.

- Every poll, with its state and votes: `curl "$POLLS/v1/admin/polls" -H "Authorization: Bearer $ADMIN_TOKEN"`
- Results, with the votes each day (`days`), to spot a flood: `curl "$POLLS/v1/admin/polls/tabs-2027-01" -H "Authorization: Bearer $ADMIN_TOKEN"`
- End it now: the same address with `/end`, as a POST. The app shows it with
  its results for three more days.
- Delete it and its votes for good: the same address, as a DELETE.

An install's id is made up by the app, so a script could vote with many:
the server trusts the voters, keeping nothing about where a vote came from.
Watch `days` for sudden jumps.

The app shows the poll that started last and hasn't ended, or else, for three
days, the one with options that ended last, with its results. An option with an `icon` the
installed app doesn't know shows the standard icon: for anything new, use an
`image`, which every version of the app can show.

## Trying it on this Mac

```sh
npx wrangler d1 execute nekosurf-polls --local --file schema.sql
echo 'ADMIN_TOKEN=local-test-token' > .dev.vars
npx wrangler dev --ip 127.0.0.1 --port 8787
```

and build the app with `--dart-define=POLLS_SERVER=http://127.0.0.1:8787`
(the iOS simulator reaches the Mac at 127.0.0.1). The admin page is at
`http://127.0.0.1:8787/admin`, with the token `local-test-token`.
