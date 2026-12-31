// The whole server, run locally by Wrangler, against a local Firestore with the app's real rules and
// a stand-in for Claude. Needs Java 21 and the Firebase CLI:  npm test
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, beforeEach, test } from 'node:test';

const project = 'demo-ask', port = 8791, claudePort = 8792;
const store = `http://127.0.0.1:8086`;
const site = 'https://agency-a1546.web.app';
const good = { topic: 'sales', period: 'thisMonth', days: 30, slowest: false };
let server, claude, calls = [], reply, state, log = '';

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const token = (uid, over = {}) => {
  const now = Math.floor(Date.now() / 1000);
  // The local Firestore takes unsigned sign-ins; the real one refuses them.
  return `${b64({ alg: 'none', typ: 'JWT' })}.${b64({ aud: project, iss: `https://securetoken.google.com/${project}`, sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now, email: `${uid}@x.pk`, firebase: { sign_in_provider: 'password', identities: {} }, ...over })}.`;
};
const ask = (uid, body = { question: 'sales kaisi hai' }, headers = {}) =>
  fetch(`http://127.0.0.1:${port}/ask`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(uid ? { authorization: `Bearer ${uid.includes('.') ? uid : token(uid)}` } : {}), ...headers },
    body: typeof body === 'string' ? body : JSON.stringify(body),
  });
const s = (v) => ({ stringValue: v });
const save = async (path, fields) => {
  const r = await fetch(`${store}/v1/projects/${project}/databases/(default)/documents/${path}`, {
    method: 'PATCH', headers: { authorization: 'Bearer owner', 'content-type': 'application/json' }, body: JSON.stringify({ fields }),
  });
  assert.equal(r.status, 200, await r.text());
};
const person = (uid, role, over = {}) => save(`users/${uid}`, { role: s(role), status: s('active'), companyId: s('c'), ...over });
const sections = (...names) => ({ sections: { arrayValue: names.length ? { values: names.map(s) } : {} } });

before(async () => {
  await save('companies/c', { status: s('active') });
  await save('companies/off', { status: s('suspended') });
  await Promise.all([
    ...['owner', 'busy', 'race', 'failing', 'filler'].map((u) => person(u, 'owner')),
    person('admin', 'admin'),
    person('salesadmin', 'admin', sections('sales')),
    person('stockadmin', 'admin', sections('stock')),
    person('noneadmin', 'admin', sections()),
    person('booker', 'booker'),
    person('disabled', 'owner', { status: s('disabled') }),
    person('suspended', 'owner', { companyId: s('off') }),
    save('platform_admins/depot', { on: { booleanValue: true } }),
  ]);
  claude = createServer(async (req, res) => {
    let body = '';
    for await (const c of req) body += c;
    calls.push({ headers: req.headers, body: JSON.parse(body) });
    const [status, message] = reply();
    res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(message));
  }).listen(claudePort, '127.0.0.1');
  state = mkdtempSync(join(tmpdir(), 'ask-'));
  const vars = { PROJECT: project, FIRESTORE: store, ANTHROPIC_URL: `http://127.0.0.1:${claudePort}`, ANTHROPIC_API_KEY: 'test-key', PER_USER: '5', PER_DAY: '40', PER_USER_ADVICE: '3', PER_DAY_ADVICE: '50' };
  server = spawn(process.execPath, ['node_modules/wrangler/bin/wrangler.js', 'dev', '--port', String(port), '--ip', '127.0.0.1', '--persist-to', state, '--show-interactive-dev-session=false',
    ...Object.entries(vars).flatMap(([k, v]) => ['--var', `${k}:${v}`])], { env: { ...process.env, WRANGLER_SEND_METRICS: 'false', WRANGLER_HIDE_BANNER: 'true' } });
  server.stdout.on('data', (d) => (log += d));
  server.stderr.on('data', (d) => (log += d));
  for (let i = 0; ; i++) {
    if (await fetch(`http://127.0.0.1:${port}/`).then((r) => r.status === 404, () => false)) break;
    if (i > 80 || server.exitCode !== null) throw new Error(`the server did not start:\n${log}`);
    await new Promise((r) => setTimeout(r, 500));
  }
});

after(async () => {
  claude?.close();
  if (process.platform === 'win32') spawnSync('taskkill', ['/pid', String(server.pid), '/t', '/f']);
  else server.kill();
  await new Promise((r) => setTimeout(r, 500));
  rmSync(state, { recursive: true, force: true, maxRetries: 5, retryDelay: 300 });
});

const says = (query, over = {}) => [200, { id: 'm', type: 'message', role: 'assistant', model: 'claude-haiku-5-5', content: [{ type: 'thinking', thinking: '', signature: 'x' }, { type: 'text', text: JSON.stringify(query) }], stop_reason: 'end_turn', stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 }, ...over }];
beforeEach(() => {
  calls = [];
  reply = () => says(good);
});

test('an owner, an admin, a sales admin and depotOS get an answer; Claude gets only the question', async () => {
  for (const uid of ['owner', 'admin', 'salesadmin', 'depot']) {
    const r = await ask(uid);
    assert.equal(r.status, 200, uid);
    assert.deepEqual(await r.json(), { query: good });
  }
  assert.equal(calls.length, 4);
  assert.equal(calls[0].headers.authorization, 'Bearer test-key');
  assert.equal(calls[0].body.model, 'claude-haiku-5-5');
  assert.deepEqual(calls[0].body.messages, [{ role: 'user', content: 'sales kaisi hai' }]);
  assert.ok(!JSON.stringify(calls).includes(token('owner').split('.')[1].slice(0, 40)) && !calls.some((c) => JSON.stringify(c.body).includes('owner')));
});

test('anyone else is refused, and costs nothing', async () => {
  assert.equal((await ask(null)).status, 401);
  for (const uid of ['booker', 'stockadmin', 'noneadmin', 'disabled', 'suspended', 'stranger']) assert.equal((await ask(uid)).status, 403, uid);
  const now = Math.floor(Date.now() / 1000);
  assert.equal((await ask('not.a.token')).status, 403);
  assert.equal((await ask(token('owner', { aud: 'other-app' }))).status, 403);
  assert.equal((await ask(token('../companies/c'))).status, 403);
  assert.equal((await ask(token('owner', { iat: now - 7200, exp: now - 3600 }))).status, 403, 'an old sign-in');
  assert.equal(calls.length, 0);
});

test('other websites, other pages and odd questions are refused', async () => {
  assert.equal((await ask('owner', undefined, { origin: 'https://evil.example' })).status, 403);
  assert.equal((await ask('owner', { question: 'x'.repeat(301) })).status, 400);
  assert.equal((await ask('owner', { question: '  ' })).status, 400);
  assert.equal((await ask('owner', { question: { a: 1 } })).status, 400);
  assert.equal((await ask('owner', 'null')).status, 400);
  assert.equal((await ask('owner', { question: 'a', pad: 'x'.repeat(5000) })).status, 413);
  assert.equal((await fetch(`http://127.0.0.1:${port}/ask`)).status, 404);
  assert.equal(calls.length, 0);
  const r = await fetch(`http://127.0.0.1:${port}/ask`, { method: 'OPTIONS', headers: { origin: site, 'access-control-request-method': 'POST' } });
  assert.equal(r.status, 204);
  assert.equal(r.headers.get('access-control-allow-origin'), site);
});

test("a question with no report gives nothing; answers outside the lists and Claude's errors are not passed on", async () => {
  reply = () => says({ ...good, topic: 'none' });
  assert.deepEqual(await (await ask('failing')).json(), { query: null });
  reply = () => says({ ...good, topic: 'secrets' });
  assert.equal((await ask('failing')).status, 502);
  reply = () => says(good, { stop_reason: 'max_tokens' });
  assert.equal((await ask('failing')).status, 502);
  reply = () => [401, { type: 'error', error: { type: 'authentication_error', message: 'bad key test-key' } }];
  const r = await ask('failing');
  assert.equal(r.status, 502);
  assert.ok(!(await r.text()).includes('key'));
  await new Promise((done) => setTimeout(done, 500));
  assert.match(log, /ask failed: Claude 401 .*bad key \[hidden\]/);
  assert.ok(!/ask failed.*(test-key|kaisi)/.test(log));
});

const tip = { title: 'Win back Shop-1', why: 'It bought Rs 5,000.', action: 'Visit Shop-1.' };
const facts = { last_30_days: { sales: 5000 } };
const advise = (uid, body = { question: 'business kaise barhaun', facts }, headers = {}) =>
  fetch(`http://127.0.0.1:${port}/advise`, { method: 'POST', headers: { authorization: `Bearer ${token(uid)}`, 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });

test('advice: for the same people, from the figures, with its own daily allowance', async () => {
  await Promise.all(['adv', 'adv2'].map((u) => person(u, 'owner')));
  reply = () => says({ summary: 'Good.', suggestions: Array(7).fill({ ...tip, extra: 'x' }) });
  const r = await advise('adv');
  assert.equal(r.status, 200);
  const { advice } = await r.json();
  assert.equal(advice.suggestions.length, 5);
  assert.deepEqual(advice.suggestions[0], tip);
  assert.ok(calls[0].body.messages[0].content.includes('{"last_30_days":{"sales":5000}}'));
  for (const uid of ['booker', 'stockadmin', 'disabled', 'stranger']) assert.equal((await advise(uid)).status, 403, uid);
  assert.equal((await advise('adv', undefined, { origin: 'https://evil.example' })).status, 403);
  for (const bad of [undefined, null, [], 'x']) assert.equal((await advise('adv', { question: 'a', facts: bad })).status, 400);
  assert.equal((await advise('adv', { question: 'a', facts: { x: 'y'.repeat(25_000) } })).status, 413);
  reply = () => says({ summary: '', suggestions: [] });
  assert.deepEqual(await (await advise('adv')).json(), { advice: null });
  reply = () => says({ summary: 'x', suggestions: [{ title: 1 }] });
  assert.equal((await advise('adv')).status, 502);
  assert.equal((await advise('adv')).status, 429, 'three a day in this test');
  assert.equal(calls.length, 3);
});

test('an app that cannot show advice is told there is no report', async () => {
  await person('older', 'owner');
  reply = () => says({ ...good, topic: 'advice' });
  assert.deepEqual(await (await ask('older')).json(), { query: null });
  assert.equal((await (await ask('older', { question: 'a', advice: true })).json()).query.topic, 'advice');
});

test('getting ready is for the same people, asks Claude nothing and uses up no question', async () => {
  const ready = (t) => fetch(`http://127.0.0.1:${port}/ready`, { method: 'POST', headers: { authorization: `Bearer ${t}` } }).then((r) => r.status);
  await person('early', 'owner');
  const early = token('early');
  for (let i = 0; i < 7; i++) assert.equal(await ready(early), 200);
  for (const uid of ['booker', 'disabled', 'stranger']) assert.equal(await ready(token(uid)), 403, uid);
  assert.equal(calls.length, 0);
  assert.equal((await ask(early)).status, 200);
});

test('a yes is remembered for that sign-in only, and not for long; a no never is', async () => {
  const { whoMayAsk } = await import('../src/who.js');
  let reads = 0, role = 'owner';
  const get = async (url) => {
    reads++;
    if (url.includes('platform_admins')) return new Response('{}', { status: 404 });
    if (url.includes('companies')) return Response.json({ fields: { status: s('active') } });
    return Response.json({ fields: { role: s(role), status: s('active'), companyId: s('c') } });
  };
  const env = { PROJECT: project }, now = Date.now(), t = token('mem');
  assert.equal(await whoMayAsk(t, env, get, now), 'mem');
  assert.equal(reads, 3);
  assert.equal(await whoMayAsk(t, env, get, now + 4 * 60_000), 'mem');
  assert.equal(reads, 3);
  role = 'booker';
  assert.equal(await whoMayAsk(`${t}x`, env, get, now), null, 'another sign-in is checked itself');
  assert.equal(await whoMayAsk(t, env, get, now + 6 * 60_000), null, 'checked again');
  role = 'owner';
  assert.equal(await whoMayAsk(t, env, get, now + 6 * 60_000), 'mem', 'a no is not remembered');
  const soon = token('soon', { exp: Math.floor(now / 1000) + 60 });
  assert.equal(await whoMayAsk(soon, env, get, now), 'soon');
  assert.equal(await whoMayAsk(soon, env, get, now + 90_000), null, 'the sign-in ran out');
});

test('each person has a daily limit, even when asking all at once', async () => {
  const all = await Promise.all(Array.from({ length: 12 }, () => ask('race').then((r) => r.status)));
  assert.equal(all.filter((c) => c === 200).length, 5);
  assert.equal(all.filter((c) => c === 429).length, 7);
  assert.equal(calls.length, 5);
});

test('everyone together has a daily limit', async () => {
  await Promise.all(Array.from({ length: 12 }, (_, i) => person(`p${i}`, 'owner')));
  let ok = 0, limited = 0;
  for (let i = 0; i < 12; i++) {
    for (const code of await Promise.all(Array.from({ length: 5 }, () => ask(`p${i}`).then((r) => r.status)))) {
      if (code === 200) ok++;
      if (code === 429) limited++;
    }
  }
  assert.equal(ok + limited, 60);
  assert.equal(ok, 40 - 16); // 4 + 4 + 2 + 1 + 5 were asked above
});
