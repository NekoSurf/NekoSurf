// Run with: node --test worker/test/*.test.js
// The Worker against D1's API over Node's own SQLite, in memory.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { handle, MAX_TEXT, SHOW_ENDED_FOR } from '../src/polls.js';

// Just enough of D1: prepare, bind, first, all, run.
function d1() {
  const db = new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('../schema.sql', import.meta.url), 'utf8'));
  return {
    prepare(sql) {
      const statement = db.prepare(sql);
      let args = [];
      const bound = {
        bind: (...a) => ((args = a), bound),
        first: async () => statement.get(...args) ?? null,
        all: async () => ({ results: statement.all(...args) }),
        run: async () => ({ meta: { changes: Number(statement.run(...args).changes) } }),
      };
      return bound;
    },
  };
}

const T0 = Date.parse('2026-12-10T12:00:00Z');
const HOUR = 60 * 60 * 1000;
const A = 'install-aaaaaaaaaaaaaaaa';
const B = 'install-bbbbbbbbbbbbbbbb';

function setUp() {
  const env = { DB: d1(), ADMIN_TOKEN: 'secret' };
  const call = async (method, path, body, { now = T0, token } = {}) => {
    const headers = { 'content-type': 'application/json' };
    if (token) headers.authorization = `Bearer ${token}`;
    const response = await handle(
      new Request(`https://polls.example${path}`, { method, headers, body: body ? JSON.stringify(body) : undefined }),
      env,
      now,
    );
    return { status: response.status, body: await response.json() };
  };
  const start = (id = 'icons', extra = {}) =>
    call('PUT', `/v1/admin/polls/${id}`, {
      question: 'Which icon should NekoSurf wear?',
      options: [
        { id: 'midnight', title: 'Midnight', icon: 'Midnight' },
        { id: 'peek', title: 'Peek', icon: 'Peek' },
      ],
      ends: new Date(T0 + 48 * HOUR).toISOString(),
      ...extra,
    }, { token: 'secret' });
  return { call, start };
}

test('no poll, nothing to show', async () => {
  const { call } = setUp();
  assert.deepEqual((await call('GET', `/v1/poll?install=${A}`)).body, { poll: null });
});

test('admin needs the token', async () => {
  const { call } = setUp();
  assert.equal((await call('PUT', '/v1/admin/polls/x', {}, { token: 'wrong' })).status, 401);
  assert.equal((await call('GET', '/v1/admin/polls/x')).status, 401);
});

test('an option may show a picture from this server, and no other', async () => {
  const { call, start } = setUp();
  const options = (image) => [{ id: 'a', title: 'A', image }, { id: 'b', title: 'B' }];
  assert.equal((await start('icons', { options: options('https://elsewhere.example/a.png') })).status, 400);
  assert.equal((await start('icons', { options: options('/polls/../secret.png') })).status, 400);
  assert.equal((await start('icons', { options: options('/polls/icons/glass.png') })).status, 200);
  const { poll } = (await call('GET', `/v1/poll?install=${A}`)).body;
  assert.deepEqual(poll.options, [{ id: 'a', title: 'A', image: '/polls/icons/glass.png' }, { id: 'b', title: 'B' }]);
});

test('admin refuses a poll without two options', async () => {
  const { start } = setUp();
  assert.equal((await start('icons', { options: [{ id: 'a', title: 'A' }] })).status, 400);
});

test('a running poll shows without results until voted', async () => {
  const { call, start } = setUp();
  assert.equal((await start()).status, 200);
  const { poll } = (await call('GET', `/v1/poll?install=${A}`)).body;
  assert.equal(poll.id, 'icons');
  assert.equal(poll.options.length, 2);
  assert.equal(poll.options[1].icon, 'Peek');
  assert.equal(poll.ended, false);
  assert.equal(poll.mine, null);
  assert.equal(poll.results, undefined);
});

test('voting shows the results, and one install counts once', async () => {
  const { call, start } = setUp();
  await start();
  let r = await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'peek' });
  assert.equal(r.status, 200);
  assert.equal(r.body.poll.mine, 'peek');
  assert.deepEqual(r.body.poll.results, { peek: 1 });

  await call('POST', '/v1/vote', { install: B, poll: 'icons', option: 'peek' });
  r = await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'midnight' });
  assert.equal(r.body.poll.mine, 'midnight');
  assert.deepEqual(r.body.poll.results, { midnight: 1, peek: 1 });

  r = await call('GET', `/v1/poll?install=${B}`);
  assert.equal(r.body.poll.mine, 'peek');
});

test('refuses a bad vote', async () => {
  const { call, start } = setUp();
  await start();
  assert.equal((await call('POST', '/v1/vote', { install: 'short', poll: 'icons', option: 'peek' })).status, 400);
  assert.equal((await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'nope' })).status, 400);
  assert.equal((await call('POST', '/v1/vote', { install: A, poll: 'other', option: 'peek' })).status, 404);
});

test('an ended poll shows its results to everyone for a while, and takes no votes', async () => {
  const { call, start } = setUp();
  await start();
  await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'peek' });
  const later = T0 + 49 * HOUR;
  let r = await call('GET', `/v1/poll?install=${B}`, null, { now: later });
  assert.equal(r.body.poll.ended, true);
  assert.deepEqual(r.body.poll.results, { peek: 1 });
  r = await call('POST', '/v1/vote', { install: B, poll: 'icons', option: 'peek' }, { now: later });
  assert.equal(r.status, 410);
  assert.deepEqual(r.body.poll.results, { peek: 1 });

  r = await call('GET', `/v1/poll?install=${B}`, null, { now: T0 + 48 * HOUR + SHOW_ENDED_FOR + 1 });
  assert.equal(r.body.poll, null);
});

test('ending a poll early, and reading its results', async () => {
  const { call, start } = setUp();
  await start();
  await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'midnight' });
  assert.equal((await call('POST', '/v1/admin/polls/icons/end', null, { token: 'secret', now: T0 + HOUR })).status, 200);
  const r = await call('GET', '/v1/admin/polls/icons', null, { token: 'secret', now: T0 + HOUR });
  assert.equal(r.body.poll.ended, true);
  assert.deepEqual(r.body.poll.results, { midnight: 1 });
});

test('a poll that starts later stays hidden till then', async () => {
  const { call, start } = setUp();
  await start('later', { starts: new Date(T0 + HOUR).toISOString() });
  assert.equal((await call('GET', `/v1/poll?install=${A}`)).body.poll, null);
  assert.equal((await call('GET', `/v1/poll?install=${A}`, null, { now: T0 + 2 * HOUR })).body.poll.id, 'later');
});

test('admin sees the votes each day', async () => {
  const { call, start } = setUp();
  await start();
  await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'peek' });
  await call('POST', '/v1/vote', { install: B, poll: 'icons', option: 'midnight' }, { now: T0 + 24 * HOUR });
  const r = await call('GET', '/v1/admin/polls/icons', null, { token: 'secret', now: T0 + 25 * HOUR });
  assert.deepEqual(r.body.poll.days, { '2026-12-10': { peek: 1 }, '2026-12-11': { midnight: 1 } });
});

test('admin lists every poll, the latest to start first, with its state and votes', async () => {
  const { call, start } = setUp();
  await start('old', { starts: new Date(T0 - 96 * HOUR).toISOString(), ends: new Date(T0 - 48 * HOUR).toISOString() });
  await start('now');
  await start('later', { starts: new Date(T0 + HOUR).toISOString() });
  await call('POST', '/v1/vote', { install: A, poll: 'now', option: 'peek' });
  await call('POST', '/v1/vote', { install: B, poll: 'now', option: 'peek' });
  assert.equal((await call('GET', '/v1/admin/polls')).status, 401);
  const { polls } = (await call('GET', '/v1/admin/polls', null, { token: 'secret' })).body;
  assert.deepEqual(polls.map((p) => [p.id, p.state, p.votes]), [['later', 'scheduled', 0], ['now', 'running', 2], ['old', 'ended', 0]]);
  assert.equal(polls[1].question, 'Which icon should NekoSurf wear?');
});

test('admin deletes a poll and its votes', async () => {
  const { call, start } = setUp();
  await start();
  await call('POST', '/v1/vote', { install: A, poll: 'icons', option: 'peek' });
  assert.equal((await call('DELETE', '/v1/admin/polls/icons')).status, 401);
  assert.equal((await call('DELETE', '/v1/admin/polls/icons', null, { token: 'secret' })).status, 200);
  assert.equal((await call('GET', `/v1/poll?install=${A}`)).body.poll, null);
  assert.deepEqual((await call('GET', '/v1/admin/polls', null, { token: 'secret' })).body.polls, []);
  // Its votes went with it: a poll started again under its name starts from none.
  await start();
  assert.equal((await call('GET', `/v1/poll?install=${A}`)).body.poll.mine, null);
  assert.equal((await call('DELETE', '/v1/admin/polls/icons/x', null, { token: 'secret' })).status, 404);
  assert.equal((await call('DELETE', '/v1/admin/polls/gone', null, { token: 'secret' })).status, 404);
});

test('a question answered in words: only apps that can show it get it', async () => {
  const { call, start } = setUp();
  await start('icons', { starts: new Date(T0 - HOUR).toISOString() });
  assert.equal((await start('missing', { question: 'What is missing?', options: undefined, text: true })).status, 200);
  const { poll } = (await call('GET', `/v1/poll?install=${A}&text=1`)).body;
  assert.equal(poll.id, 'missing');
  assert.equal(poll.text, true);
  assert.deepEqual(poll.options, []);
  assert.equal((await call('GET', `/v1/poll?install=${A}`)).body.poll.id, 'icons');
});

test('written answers: one each, can change, and only the admin reads them all', async () => {
  const { call, start } = setUp();
  await start('missing', { options: undefined, text: true });
  let r = await call('POST', '/v1/vote', { install: A, poll: 'missing', text: '  Posting \n' });
  assert.equal(r.status, 200);
  assert.equal(r.body.poll.mine, 'Posting');
  await call('POST', '/v1/vote', { install: B, poll: 'missing', text: 'Widgets' }, { now: T0 + 1 });
  await call('POST', '/v1/vote', { install: A, poll: 'missing', text: 'Posting 🐈' }, { now: T0 + 2 });

  r = await call('GET', `/v1/poll?install=${B}&text=1`);
  assert.equal(r.body.poll.mine, 'Widgets');
  assert.ok(!JSON.stringify(r.body).includes('Posting'));

  assert.equal((await call('GET', '/v1/admin/polls/missing')).status, 401);
  r = await call('GET', '/v1/admin/polls/missing', null, { token: 'secret' });
  assert.deepEqual(r.body.poll.answers, [
    { text: 'Posting 🐈', at: new Date(T0 + 2).toISOString() },
    { text: 'Widgets', at: new Date(T0 + 1).toISOString() },
  ]);
  const { polls } = (await call('GET', '/v1/admin/polls', null, { token: 'secret' })).body;
  assert.deepEqual([polls[0].text, polls[0].votes], [true, 2]);
});

test('refuses a bad written answer', async () => {
  const { call, start } = setUp();
  await start('missing', { options: undefined, text: true });
  const status = async (body) => (await call('POST', '/v1/vote', { install: A, poll: 'missing', ...body })).status;
  assert.equal(await status({ text: '  ' }), 400);
  assert.equal(await status({ text: 'a'.repeat(MAX_TEXT + 1) }), 400);
  assert.equal(await status({ text: 7 }), 400);
  assert.equal(await status({ option: 'peek' }), 400);
  await start('icons');
  assert.equal((await call('POST', '/v1/vote', { install: A, poll: 'icons', text: 'peek' })).status, 400);
});

test('an ended question takes no answers and no longer shows', async () => {
  const { call, start } = setUp();
  await start('missing', { options: undefined, text: true });
  const now = T0 + 49 * HOUR;
  const r = await call('POST', '/v1/vote', { install: A, poll: 'missing', text: 'Late' }, { now });
  assert.equal(r.status, 410);
  assert.equal(r.body.poll.results, undefined);
  assert.equal((await call('GET', `/v1/poll?install=${A}&text=1`, null, { now })).body.poll, null);
});

test("a poll with votes can't become the other kind", async () => {
  const { call, start } = setUp();
  await start();
  const text = { options: undefined, text: true };
  assert.equal((await start('icons', text)).status, 200);
  await call('POST', '/v1/vote', { install: A, poll: 'icons', text: 'Peek' });
  assert.equal((await start('icons')).status, 409);
  assert.equal((await start('icons', { ...text, question: 'Which, and why?' })).status, 200);
});
