// Outside the browser. On Android there are two kinds of update:
//  - an automatic one (Shorebird): downloaded while the app is in use, starts when the app is reopened;
//  - a whole new app, needed only when the phone's side of it changes. web/app-version.json on the
//    website says which one is newest.
// The computer versions have neither.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shorebird_code_push/shorebird_code_push.dart';

// Answered by MainActivity.kt.
const _phone = MethodChannel('depotos/app');

bool get canRefresh => Platform.isAndroid;

const String updateReadyText = 'Update ready. Save your work, then restart.';
const String refreshLabel = 'Restart';

final ShorebirdUpdater _updater = ShorebirdUpdater();

String _mark(Patch? p) => 'patch ${p?.number ?? 0}';

/// The version this app was opened with. Null when it wasn't built for automatic updates.
Future<String?> runningVersion() async {
  try {
    return _updater.isAvailable ? _mark(await _updater.readCurrentPatch()) : null;
  } catch (e) {
    debugPrint('Running version not known: $e');
    return null;
  }
}

/// The version the app will have when it is next opened, after downloading any new one.
Future<String?> siteVersion() async {
  try {
    if (!_updater.isAvailable) return null;
    if (await _updater.checkForUpdate() == UpdateStatus.outdated) await _updater.update();
    return _mark(await _updater.readNextPatch());
  } catch (e) {
    debugPrint('Update not checked: $e'); // no signal: looked at again later
    return null;
  }
}

/// Closes and reopens the app, which starts the downloaded update.
void refreshPage() => _phone.invokeMethod<void>('restart').catchError((Object e) => debugPrint('Restart failed: $e'));

/// Where to get a newer app than this one ('' when there is no link); null when this is the newest.
Future<String?> newerApp() async {
  try {
    final mine = await _phone.invokeMethod<int>('build');
    final r = await http.get(Uri.parse('https://agency-a1546.web.app/app-version.json')).timeout(const Duration(seconds: 15));
    return r.statusCode == 200 && mine != null ? newerAppLink(r.body, mine) : null;
  } catch (e) {
    debugPrint('Newest app not checked: $e');
    return null;
  }
}

/// Reads app-version.json. Anything else (a Wi-Fi sign-in page, say) counts as nothing new.
@visibleForTesting
String? newerAppLink(String body, int mine) {
  try {
    final j = jsonDecode(body);
    if (j is! Map || j['android'] is! int || (j['android'] as int) <= mine) return null;
    final link = j['link'];
    return link is String && link.startsWith('https://') ? link : '';
  } on FormatException {
    return null;
  }
}

void openLinkOnPhone(String url) =>
    _phone.invokeMethod<void>('open', url).catchError((Object e) => debugPrint('Link not opened: $e'));
