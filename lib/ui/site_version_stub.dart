// Outside the browser the app isn't updated by refreshing, so there is no version to look up
// (see site_version_web.dart).
const bool canRefresh = false;

Future<String?> siteVersion() async => null;

void refreshPage() {}
