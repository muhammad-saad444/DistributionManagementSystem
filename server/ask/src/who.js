// Who is asking. Their depotOS sign-in is used to read their own profile from Firestore: Google
// checks that the sign-in is genuine and current, and the database rules that it is theirs.

/** The person's id when they may use Ask depotOS, else null. Throws when that can't be checked. */
export async function whoMayAsk(token, env, get = fetch) {
  const uid = uidIn(token, env.PROJECT);
  if (!uid) return null;
  const base = `${env.FIRESTORE ?? 'https://firestore.googleapis.com'}/v1/projects/${env.PROJECT}/databases/(default)/documents`;
  const read = async (path) => {
    const r = await get(`${base}/${path}`, { headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(8000) });
    if (r.ok) return (await r.json()).fields ?? {};
    await r.body?.cancel();
    if ([400, 401, 403, 404].includes(r.status)) return null;
    throw new Error(`Firestore answered ${r.status}`);
  };
  const me = await read(`users/${uid}`);
  if (me && (await allowed(me, read))) return uid;
  return (await read(`platform_admins/${uid}`)) ? uid : null; // depotOS itself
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
function uidIn(token, project) {
  try {
    const part = token.split('.')[1].replaceAll('-', '+').replaceAll('_', '/');
    const t = JSON.parse(atob(part));
    if (t.aud !== project || t.iss !== `https://securetoken.google.com/${project}`) return null;
    if (!(t.exp > Date.now() / 1000)) return null;
    return typeof t.sub === 'string' && /^[\w-]{1,128}$/.test(t.sub) ? t.sub : null;
  } catch {
    return null;
  }
}
