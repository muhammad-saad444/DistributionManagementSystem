// The company's logins (`sessions`): each person's name and email, by uid. Everyone in the company
// can read these, unlike the users themselves.
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/data/fast_firestore.dart';

/// One login's saved fields, or null when it has none. [quick]: on a slow signal, this phone's copy.
Future<Map<String, dynamic>?> readLogin(String uid, {bool quick = false}) async {
  final ref = companyCol('sessions').doc(uid);
  return (quick ? await quickDoc(ref) : await ref.get()).data();
}

/// The login with this [email] (its saved fields), or null. [quick]: on a slow signal, this phone's copy.
Future<Map<String, dynamic>?> readLoginByEmail(String? email, {bool quick = false}) async {
  final e = (email ?? '').trim();
  if (e.isEmpty) return null;
  final q = companyCol('sessions').where('email', isEqualTo: e).limit(1);
  final snap = quick ? await quickQuery(q) : await q.get();
  return snap.docs.isEmpty ? null : snap.docs.first.data();
}

/// Every login as `uid`, `username` and `email` (empty when missing); [bookersOnly] leaves out the office.
Future<List<Map<String, String>>> readLogins({bool bookersOnly = false}) async {
  final isBooker = bookersOnly ? await bookerFilter() : null;
  final snap = await companyCol('sessions').get();
  String s(dynamic v) => (v ?? '').toString();
  return [
    for (final m in snap.docs.map((d) => d.data()))
      if (isBooker == null || isBooker(s(m['uid']), s(m['email'])))
        {'uid': s(m['uid']), 'username': s(m['username']), 'email': s(m['email'])},
  ];
}
