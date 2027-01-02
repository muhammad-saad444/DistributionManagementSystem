// Who is signed in on this device, for screens that only need to know that (never Firebase itself).
import 'package:firebase_auth/firebase_auth.dart';

/// The signed-in login, or null when nobody is. [email] and [name] are empty when it has none.
({String uid, String email, String name})? get signedIn {
  final u = FirebaseAuth.instance.currentUser;
  return u == null ? null : (uid: u.uid, email: u.email ?? '', name: u.displayName ?? '');
}
