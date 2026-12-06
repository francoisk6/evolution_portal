bool get systemNotifySupported => false;

/// 'granted' | 'denied' | 'default' | 'unsupported'
String get systemNotifyPermission => 'unsupported';

Future<String> requestSystemNotifyPermission() async => 'unsupported';

/// True when the app is not visible (hidden tab / minimised window).
bool get appInBackground => false;

void showSystemNotification(String title, String body, {String? tag}) {}
