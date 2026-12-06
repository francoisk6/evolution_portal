/// System notifications for "your order finished" while the app is in the
/// background. Web: the browser Notification API. Other platforms: not
/// supported yet (calls are no-ops).
library;

export 'system_notify_stub.dart' if (dart.library.html) 'system_notify_web.dart';
