// The server behind "Ask depotOS". It keeps the Anthropic key away from the app: the app sends a
// question and the person's sign-in, and gets back which report to show. Only a request for business
// advice carries figures, under codes instead of names (advise.js). Nothing is kept.
import Anthropic from '@anthropic-ai/sdk';
import { DurableObject } from 'cloudflare:workers';
import { advise } from './advise.js';
import { understand } from './understand.js';
import { whoMayAsk } from './who.js';

const longest = 300; // letters, as in the app

export default {
  async fetch(request, env) {
    const origin = request.headers.get('origin');
    const sites = env.SITES.split(',');
    const headers = { 'cache-control': 'no-store', vary: 'origin' };
    if (origin && sites.includes(origin)) headers['access-control-allow-origin'] = origin;
    const say = (status, body) => Response.json(body, { status, headers });

    // Other websites are turned away; the Android app sends no origin.
    if (origin && !sites.includes(origin)) return say(403, { error: 'not-allowed' });
    if (request.method === 'OPTIONS') {
      return new Response(null, {
        status: 204,
        headers: { ...headers, 'access-control-allow-methods': 'POST', 'access-control-allow-headers': 'authorization, content-type', 'access-control-max-age': '86400' },
      });
    }
    const page = new URL(request.url).pathname;
    if (request.method !== 'POST' || !['/ask', '/ready', '/advise'].includes(page)) return say(404, { error: 'not-found' });

    const token = (request.headers.get('authorization') ?? '').match(/^Bearer (\S{1,4096})$/)?.[1];
    if (!token) return say(401, { error: 'sign-in' });
    if (Number(request.headers.get('content-length') ?? Infinity) > (page === '/advise' ? 24_000 : 4000)) return say(413, { error: 'too-long' });
    // The app calls this as its page opens, so the first question doesn't wait for these checks.
    if (page === '/ready') {
      try {
        if (!(await whoMayAsk(token, env))) return say(403, { error: 'not-allowed' });
        await limitsOf(env).ready();
        return say(200, {});
      } catch (e) {
        console.error('ready failed:', why(e, env, '', token));
        return say(502, { error: 'unavailable' });
      }
    }
    let question, facts, canAdvise;
    try {
      ({ question, facts, advice: canAdvise } = await request.json());
    } catch {
      return say(400, { error: 'question' });
    }
    if (typeof question !== 'string' || !question.trim() || question.length > longest) return say(400, { error: 'question' });
    if (page === '/advise' && (typeof facts !== 'object' || !facts || Array.isArray(facts))) return say(400, { error: 'facts' });

    const start = Date.now();
    try {
      const uid = await whoMayAsk(token, env);
      if (!uid) return say(403, { error: 'not-allowed' });
      const checked = Date.now();
      // Advice takes more of Claude's time, so it has its own, smaller allowance.
      const [kind, mine, all] = page === '/advise' ? ['advice', env.PER_USER_ADVICE, env.PER_DAY_ADVICE] : ['all', env.PER_USER, env.PER_DAY];
      if (!(await limitsOf(env, kind).take(uid, Number(mine), Number(all)))) return say(429, { error: 'limit' });
      // ANTHROPIC_URL is only set in the tests.
      const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY, baseURL: env.ANTHROPIC_URL, ...(page === '/advise' ? { timeout: 30_000, maxRetries: 0 } : { timeout: 6_000, maxRetries: 1 }) });
      const counted = Date.now();
      let body;
      if (page === '/advise') {
        body = { advice: await advise(client, question.trim(), facts) };
      } else {
        const query = await understand(client, question.trim());
        body = { query: query?.topic === 'advice' && !canAdvise ? null : query }; // an app that can't show it
      }
      console.log(`${page} answered in ${Date.now() - start} ms: sign-in ${checked - start}, limit ${counted - checked}, Claude ${Date.now() - counted}`);
      return say(200, body);
    } catch (e) {
      console.error('ask failed:', why(e, env, question, token));
      return say(502, { error: 'unavailable' });
    }
  },
};

const limitsOf = (env, kind = 'all') => env.LIMITS.get(env.LIMITS.idFromName(kind));

/** What went wrong, for the log: never the question, the sign-in or the key. */
function why(e, env, question, token) {
  if (!env.ANTHROPIC_API_KEY) return 'ANTHROPIC_API_KEY is not set on this server';
  let text = e instanceof Anthropic.APIError ? `Claude ${e.status} ${e.name}: ${e.message}` : String(e?.message);
  for (const secret of [env.ANTHROPIC_API_KEY, token, question.trim()].filter(Boolean)) text = text.replaceAll(secret, '[hidden]');
  return text.replace(/sk-ant-\S+/g, '[hidden]').slice(0, 400);
}

/** Counts the day's questions, in one place, so many at once can't slip past the limits. */
export class Limits extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.storage.sql.exec('CREATE TABLE IF NOT EXISTS asked (day TEXT, uid TEXT, n INTEGER, PRIMARY KEY (day, uid))');
  }

  ready() {} // being called is what starts it

  take(uid, perUser, perDay) {
    const sql = this.ctx.storage.sql;
    const day = new Date(Date.now() + 5 * 3600_000).toISOString().slice(0, 10); // Pakistan's date
    sql.exec('DELETE FROM asked WHERE day <> ?', day);
    const mine = sql.exec('SELECT n FROM asked WHERE uid = ?', uid).toArray()[0]?.n ?? 0;
    const all = sql.exec('SELECT COALESCE(SUM(n), 0) AS n FROM asked').one().n;
    // Anything that isn't a number refuses, rather than letting everything through.
    if (!(mine < perUser && all < perDay)) return false;
    sql.exec('INSERT INTO asked VALUES (?, ?, 1) ON CONFLICT (day, uid) DO UPDATE SET n = n + 1', day, uid);
    return true;
  }
}
