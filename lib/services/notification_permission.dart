import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

import 'crash_log.dart';

/// Android 13+: уведомление с кнопками плеера (мини-плеер в шторке и на
/// экране блокировки) показывается только при выданном разрешении.
/// Вызывается, когда окно уже на экране — до этого система отказывает молча.
Future<bool> ensureNotificationPermission() async {
  if (!Platform.isAndroid) return true;
  try {
    var st = await Permission.notification.status;
    if (st.isDenied) st = await Permission.notification.request();
    CrashLog.write('разрешение на уведомления: $st');
    return st.isGranted;
  } catch (e, st) {
    CrashLog.error(e, st, where: 'notification permission');
    return false;
  }
}
