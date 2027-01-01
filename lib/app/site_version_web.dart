// In the browser: which version of the app the website is handing out now.
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const bool canRefresh = true;

/// The website's fingerprint of the app's code, which changes with every release that changes the
/// app. Only the headers are fetched. Null when the website can't be reached.
Future<String?> siteVersion() async {
  try {
    final r = await web.window
        .fetch('main.dart.js'.toJS, web.RequestInit(method: 'HEAD', cache: 'no-store'))
        .toDart
        .timeout(const Duration(seconds: 15));
    // A Wi-Fi sign-in page can answer in the website's place; it isn't a new version.
    if (!r.ok || !(r.headers.get('content-type') ?? '').contains('javascript')) return null;
    return r.headers.get('etag');
  } catch (_) {
    return null;
  }
}

void refreshPage() => web.window.location.reload();

const String updateReadyText = 'Update available. Save your work, then refresh.';
const String refreshLabel = 'Refresh';

/// Not known when the page opens; the first look at the website notes it.
Future<String?> runningVersion() async => null;

/// The website has no app to install.
Future<String?> newerApp() async => null;

void openLinkOnPhone(String url) {}
