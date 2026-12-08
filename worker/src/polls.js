// The polls on NekoSurf's Boards tab, over a D1 database (schema.sql); the
// Worker is index.js. See README.md.
//
// For the app:
//   GET  /v1/poll?install=<id>    the poll running now, or that ended lately
//   POST /v1/vote                  {install, poll, option}: votes, or changes
//                                  the vote, while the poll runs
// Both answer {"poll": <poll or null>}; a poll's results come only once the
// install has voted, or the poll has ended.
//
// Each install votes once. Its id is made up by the app, so a script could
// make up many; the votes each day (in admin's results) show such a flood.
//
// For the maintainer, with "Authorization: Bearer <ADMIN_TOKEN>" (the page
// for it is public/admin.html, at /admin):
//   GET    /v1/admin/polls            every poll, the latest to start first,
//                                     with its state and number of votes
//   PUT    /v1/admin/polls/<id>       {question, options, starts?, ends}: starts
//                                     or changes a poll
//   POST   /v1/admin/polls/<id>/end   ends it now
//   GET    /v1/admin/polls/<id>       the poll with its results, and the votes
//                                     each day, to spot a flood
//   DELETE /v1/admin/polls/<id>       deletes it and its votes, for good

/// How long an ended poll still shows, with its results.
export const SHOW_ENDED_FOR = 3 * 24 * 60 * 60 * 1000;

const INSTALL = /^[A-Za-z0-9-]{16,64}$/;
const ID = /^[A-Za-z0-9_-]{1,64}$/;
// An option's picture: a PNG in public/polls, served by this Worker, so the
// app asks no other server.
const IMAGE = /^\/polls\/[A-Za-z0-9_\/-]{1,120}\.png$/;

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });

const fail = (status, error) => json({ error }, status);

async function results(db, poll) {
  const { results: rows } = await db
    .prepare('SELECT option, COUNT(*) AS votes FROM votes WHERE poll = ? GROUP BY option')
    .bind(poll)
    .all();
  return Object.fromEntries(rows.map((r) => [r.option, r.votes]));
}

/// A poll as the app sees it, for [install].
async function view(db, row, install, now) {
  const ended = now >= row.ends;
  const mine = install
    ? (await db.prepare('SELECT option FROM votes WHERE poll = ? AND install = ?').bind(row.id, install).first())?.option ?? null
    : null;
  const poll = {
    id: row.id,
    question: row.question,
    options: JSON.parse(row.options),
    ends: new Date(row.ends).toISOString(),
    ended,
    mine,
  };
  if (ended || mine !== null) {
    poll.results = await results(db, row.id);
  }
  return poll;
}

/// The poll running now (the latest to start), or else the latest that ended
/// within [SHOW_ENDED_FOR].
async function currentPoll(db, now) {
  return (
    (await db.prepare('SELECT * FROM polls WHERE starts <= ?1 AND ends > ?1 ORDER BY starts DESC LIMIT 1').bind(now).first()) ??
    (await db.prepare('SELECT * FROM polls WHERE ends <= ?1 AND ends > ?2 ORDER BY ends DESC LIMIT 1').bind(now, now - SHOW_ENDED_FOR).first())
  );
}

async function readJson(request) {
  try {
    return await request.json();
  } catch {
    return null;
  }
}

function validOptions(options) {
  return (
    Array.isArray(options) &&
    options.length >= 2 &&
    options.length <= 20 &&
    options.every((o) => o && ID.test(o.id) && typeof o.title === 'string' && o.title.length > 0 && (o.icon === undefined || ID.test(o.icon)) && (o.image === undefined || IMAGE.test(o.image))) &&
    new Set(options.map((o) => o.id)).size === options.length
  );
}

async function admin(request, env, path, now) {
  const token = env.ADMIN_TOKEN;
  if (!token || request.headers.get('authorization') !== `Bearer ${token}`) {
    return fail(401, 'unauthorized');
  }
  const db = env.DB;
  if (path === '/v1/admin/polls') {
    if (request.method !== 'GET') return fail(405, 'method not allowed');
    const { results: rows } = await db
      .prepare('SELECT p.id, p.question, p.starts, p.ends, COUNT(v.install) AS votes FROM polls p ' +
        'LEFT JOIN votes v ON v.poll = p.id GROUP BY p.id ORDER BY p.starts DESC')
      .all();
    return json({
      polls: rows.map((r) => ({
        id: r.id,
        question: r.question,
        starts: new Date(r.starts).toISOString(),
        ends: new Date(r.ends).toISOString(),
        state: now < r.starts ? 'scheduled' : now < r.ends ? 'running' : 'ended',
        votes: r.votes,
      })),
    });
  }
  const match = path.match(/^\/v1\/admin\/polls\/([^/]+)(\/end)?$/);
  if (!match || !ID.test(match[1])) {
    return fail(404, 'not found');
  }
  const id = match[1];
  if (match[2]) {
    if (request.method !== 'POST') return fail(405, 'method not allowed');
    const { meta } = await db.prepare('UPDATE polls SET ends = ?1 WHERE id = ?2 AND ends > ?1').bind(now, id).run();
    return meta.changes ? json({ ended: id }) : fail(404, 'no running poll with that id');
  }
  if (request.method === 'DELETE') {
    await db.prepare('DELETE FROM votes WHERE poll = ?').bind(id).run();
    const { meta } = await db.prepare('DELETE FROM polls WHERE id = ?').bind(id).run();
    return meta.changes ? json({ deleted: id }) : fail(404, 'no poll with that id');
  }
  if (request.method === 'PUT') {
    const body = await readJson(request);
    const starts = body?.starts ? Date.parse(body.starts) : now;
    const ends = Date.parse(body?.ends ?? '');
    if (!body || typeof body.question !== 'string' || !body.question || !validOptions(body.options) || !(ends > starts)) {
      return fail(400, 'needs question, 2 to 20 options ({id, title, icon?, image?}) and ends after starts');
    }
    const options = JSON.stringify(body.options.map(({ id, title, icon, image }) => ({ id, title, ...(icon && { icon }), ...(image && { image }) })));
    await db
      .prepare('INSERT INTO polls (id, question, options, starts, ends) VALUES (?1, ?2, ?3, ?4, ?5) ' +
        'ON CONFLICT (id) DO UPDATE SET question = ?2, options = ?3, starts = ?4, ends = ?5')
      .bind(id, body.question, options, starts, ends)
      .run();
  } else if (request.method !== 'GET') {
    return fail(405, 'method not allowed');
  }
  const row = await db.prepare('SELECT * FROM polls WHERE id = ?').bind(id).first();
  if (!row) return fail(404, 'no poll with that id');
  const poll = await view(db, row, null, now);
  poll.starts = new Date(row.starts).toISOString();
  poll.results = await results(db, id);
  const { results: days } = await db
    .prepare("SELECT date(at / 1000, 'unixepoch') AS day, option, COUNT(*) AS votes FROM votes WHERE poll = ? GROUP BY day, option ORDER BY day")
    .bind(id)
    .all();
  poll.days = {};
  for (const { day, option, votes } of days) {
    (poll.days[day] ??= {})[option] = votes;
  }
  return json({ poll });
}

export async function handle(request, env, now = Date.now()) {
  const url = new URL(request.url);
  const db = env.DB;

  if (url.pathname.startsWith('/v1/admin/')) {
    return admin(request, env, url.pathname, now);
  }

  if (url.pathname === '/v1/poll') {
    if (request.method !== 'GET') return fail(405, 'method not allowed');
    const install = url.searchParams.get('install');
    const row = await currentPoll(db, now);
    return json({ poll: row ? await view(db, row, install && INSTALL.test(install) ? install : null, now) : null });
  }

  if (url.pathname === '/v1/vote') {
    if (request.method !== 'POST') return fail(405, 'method not allowed');
    const body = await readJson(request);
    if (!body || !INSTALL.test(body.install ?? '') || !ID.test(body.poll ?? '') || !ID.test(body.option ?? '')) {
      return fail(400, 'needs install, poll and option');
    }
    const row = await db.prepare('SELECT * FROM polls WHERE id = ?').bind(body.poll).first();
    if (!row || row.starts > now) return fail(404, 'no such poll');
    if (now >= row.ends) return json({ poll: await view(db, row, body.install, now) }, 410);
    if (!JSON.parse(row.options).some((o) => o.id === body.option)) return fail(400, 'no such option');
    await db
      .prepare('INSERT INTO votes (poll, install, option, at) VALUES (?1, ?2, ?3, ?4) ' +
        'ON CONFLICT (poll, install) DO UPDATE SET option = ?3, at = ?4')
      .bind(body.poll, body.install, body.option, now)
      .run();
    return json({ poll: await view(db, row, body.install, now) });
  }

  return fail(404, 'not found');
}
