// Password resets to a booker's secondary email, approved by their admin.
//
//  1. requestPasswordReset (anyone, from the login screen): a booker who forgot their password
//     asks for a reset. It only goes ahead for a booker whose admin saved a secondary email
//     (users/{uid}.recoveryEmail); the answer is the same either way, so nobody can probe logins.
//  2. decidePasswordRequest (the booker's admins): Approve makes a Firebase reset link for the
//     booker's login and emails it to the secondary email; Decline closes the request.
//
// Email goes out through an SMTP account set as secrets (see README.md):
//   firebase functions:secrets:set SMTP_USER   (e.g. the Gmail address that sends)
//   firebase functions:secrets:set SMTP_PASS   (its app password)
const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { defineSecret } = require('firebase-functions/params');
const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const nodemailer = require('nodemailer');

initializeApp();
const db = getFirestore();
const SMTP_USER = defineSecret('SMTP_USER');
const SMTP_PASS = defineSecret('SMTP_PASS');

const str = (v) => (v == null ? '' : String(v)).trim();
const SAME_ANSWER = { ok: true };

/** The user doc for a login email (as typed), or null. */
async function userByLogin(login) {
  const email = str(login).toLowerCase();
  if (!email || !email.includes('@') || email.length > 200) return null;
  const snap = await db.collection('users').where('email', '==', email).limit(2).get();
  return snap.size === 1 ? snap.docs[0] : null;
}

/** Where a company keeps its records: one still on the original shared collections (legacyData)
 *  uses the top-level ones, like the app's companyCol(). */
async function companyCol(companyId, name) {
  const c = await db.collection('companies').doc(companyId).get();
  return c.exists && c.get('legacyData') === true
    ? db.collection(name)
    : db.collection('companies').doc(companyId).collection(name);
}

exports.requestPasswordReset = onCall({ region: 'us-central1' }, async (req) => {
  const doc = await userByLogin(req.data && req.data.login);
  if (!doc) return SAME_ANSWER;
  const u = doc.data();
  const recovery = str(u.recoveryEmail).toLowerCase();
  if (u.role !== 'booker' || u.status !== 'active' || !u.companyId || !recovery) return SAME_ANSWER;

  // One open request at a time per booker.
  const open = await db.collection('password_requests')
    .where('uid', '==', doc.id).where('status', '==', 'pending').limit(1).get();
  if (!open.empty) return SAME_ANSWER;

  await db.collection('password_requests').add({
    uid: doc.id,
    companyId: u.companyId,
    name: str(u.name),
    loginEmail: str(u.email).toLowerCase(),
    recoveryEmail: recovery,
    status: 'pending',
    at: FieldValue.serverTimestamp(),
  });
  return SAME_ANSWER;
});

exports.decidePasswordRequest = onCall({ region: 'us-central1', secrets: [SMTP_USER, SMTP_PASS] }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Sign in first.');
  const id = str(req.data && req.data.requestId);
  const approve = req.data && req.data.approve === true;
  if (!id) throw new HttpsError('invalid-argument', 'No request given.');

  const ref = db.collection('password_requests').doc(id);
  const r = await ref.get();
  if (!r.exists) throw new HttpsError('not-found', 'This request is gone.');
  const q = r.data();
  if (q.status !== 'pending') throw new HttpsError('failed-precondition', 'This request was already handled.');

  // Only an active admin (or the owner) of the booker's company who may manage people.
  const me = (await db.collection('users').doc(req.auth.uid).get()).data() || {};
  const admin = ['owner', 'admin'].includes(me.role) && me.status === 'active' && me.companyId === q.companyId
    && (me.role === 'owner' || !Array.isArray(me.sections) || me.sections.includes('team'));
  if (!admin) throw new HttpsError('permission-denied', 'Only your company admins can decide this.');

  // The booker must still be the same active booker with the same secondary email.
  const u = (await db.collection('users').doc(q.uid).get()).data() || {};
  const recovery = str(u.recoveryEmail).toLowerCase();
  const byName = str(me.name) || str(me.email);
  if (approve && (u.role !== 'booker' || u.status !== 'active' || u.companyId !== q.companyId || recovery !== q.recoveryEmail)) {
    throw new HttpsError('failed-precondition', "This booker's details changed since the request. Ask them to request again.");
  }

  if (approve) {
    const link = await getAuth().generatePasswordResetLink(q.loginEmail);
    const mail = nodemailer.createTransport({ service: 'gmail', auth: { user: SMTP_USER.value(), pass: SMTP_PASS.value() } });
    await mail.sendMail({
      from: `depotOS <${SMTP_USER.value()}>`,
      to: recovery,
      subject: 'Reset your depotOS password',
      text: `Hi ${q.name || ''},\n\n`
        + `${byName} approved a password reset for your depotOS login (${q.loginEmail}).\n\n`
        + `Choose a new password here:\n${link}\n\n`
        + 'The link works once and expires soon. If you did not ask for this, tell your admin.\n',
    });
  }

  await ref.update({
    status: approve ? 'sent' : 'declined',
    decidedBy: req.auth.uid,
    decidedByName: byName,
    decidedAt: FieldValue.serverTimestamp(),
  });
  await (await companyCol(q.companyId, 'audit_log')).add({
    at: FieldValue.serverTimestamp(),
    by: req.auth.uid,
    byName,
    area: 'team',
    action: 'edit',
    refId: q.uid,
    title: approve ? `Password reset sent: ${q.name}` : `Password reset declined: ${q.name}`,
    changes: approve ? [{ field: 'Reset link', from: '', to: `sent to ${recovery}` }] : [],
  });
  return { ok: true, sentTo: approve ? recovery : '' };
});
