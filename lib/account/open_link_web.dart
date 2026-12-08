// In the browser: opens a link (e.g. mailto:, which starts the admin's email app).
import 'package:web/web.dart' as web;

/// Opens [url]; false when it couldn't.
bool openLink(String url) {
  try {
    web.window.open(url, '_blank');
    return true;
  } catch (_) {
    return false;
  }
}
