import 'package:web/web.dart' as web;

const _key = 'ringmaster.page-refresh.v1';

String? readPageRefreshLocation() {
  try {
    return web.window.sessionStorage.getItem(_key);
  } catch (_) {
    return null;
  }
}

void writePageRefreshLocation(String? value) {
  try {
    final storage = web.window.sessionStorage;
    if (value == null) {
      storage.removeItem(_key);
    } else {
      storage.setItem(_key, value);
    }
  } catch (_) {
    // Browsers can disable tab storage. Navigation still works in that tab.
  }
}
