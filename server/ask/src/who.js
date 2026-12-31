// Who is asking. Their depotOS sign-in is used to read their own profile from Firestore: Google
// checks that the sign-in is genuine and current, and the database rules that it is theirs.

// Checking takes a second or two, so a yes is remembered for a few minutes, for that exact sign-in.
// Someone disabled meanwhile could have a few more questions sorted; they get no records from here.
const remembered = new Map(); // sign-in → [until, uid]
const minutes = 5;

/** The person's id when they may use Ask depotOS, else null. Throws when that can't be checked. */
export async function whoMayAsk(token, env, get = fetch, now = Date.now()) {
  const known = remembered.get(token);
  if (known && known[0] > now) return known[1];
  remembered.delete(token);
  const sign = signInOf(token, env.PROJECT, now);
  const uid = sign && (await check(sign.uid, token, env, get));
  if (!uid) return null;
  if (remembered.size >= 500) remembered.clear();
  remembered.set(token, [Math.min(now + minutes * 60_000, sign.exp * 1000), uid]);
  return uid;
}

async function check(uid, token, env, get) {
  const base = `${env.FIRESTORE ?? 'https://firestore.googleapis.com'}/v1/projects/${env.PROJECT}/databases/(default)/documents`;
  const read = async (path) => {
    const r = await get(`${base}/${path}`, { headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(8000) });
    if (r.ok) return (await r.json()).fields ?? {};
    await r.body?.cancel();
    if ([400, 401, 403, 404].includes(r.status)) return null;
    throw new Error(`Firestore answered ${r.status}`);
  };
  const [me, depot] = await Promise.all([read(`users/${uid}`), read(`platform_admins/${uid}`)]);
  return depot /* depotOS itself */ || (me && (await allowed(me, read))) ? uid : null;
}

// The same people who see it in the app's menu: owners, and admins with the Sales section.
async function allowed(me, read) {
  const role = me.role?.stringValue;
  if (me.status?.stringValue !== 'active' || (role !== 'owner' && role !== 'admin')) return false;
  if (role === 'admin' && me.sections?.arrayValue && !(me.sections.arrayValue.values ?? []).some((s) => s.stringValue === 'sales')) return false;
  const company = me.companyId?.stringValue;
  if (!company || !/^[\w-]+$/.test(company)) return false;
  return (await read(`companies/${company}`))?.status?.stringValue === 'active';
}

// Only says whose profile to read; Firestore is what checks the signature.
function signInOf(token, project, now) {
  try {
    const part = token.split('.')[1].replaceAll('-', '+').replaceAll('_', '/');
    const t = JSON.parse(atob(part));
    if (t.aud !== project || t.iss !== `https://securetoken.google.com/${project}`) return null;
    if (!(t.exp > now / 1000)) return null;
    return typeof t.sub === 'string' && /^[\w-]{1,128}$/.test(t.sub) ? { uid: t.sub, exp: t.exp } : null;
  } catch {
    return null;
  }
}
