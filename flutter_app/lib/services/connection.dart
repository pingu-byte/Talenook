import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthRetryableFetchException;

/// Thrown instead of trying to save something without a connection.
class OfflineException implements Exception {
  const OfflineException();

  @override
  String toString() => "You're offline.";
}

/// Knows whether the phone has Wi-Fi or cellular.
class Connection {
  Connection._();

  /// true while Wi-Fi and cellular are both off. Screens listen to this, so
  /// they update by themselves when the connection comes back.
  static final offline = ValueNotifier<bool>(false);

  static final _connectivity = Connectivity();

  /// Called once in main(), before the first screen.
  static Future<void> start() async {
    _connectivity.onConnectivityChanged.listen(_update, onError: (_) {});
    // Look again whenever you come back to the app.
    AppLifecycleListener(onResume: refresh);
    await refresh();
  }

  static Future<void> refresh() async {
    try {
      _update(
        await _connectivity.checkConnectivity().timeout(
          const Duration(seconds: 2),
        ),
      );
    } catch (_) {
      // Can't tell: act as if online and let the request itself decide.
      offline.value = false;
    }
  }

  static void _update(List<ConnectivityResult> now) {
    offline.value = now.every((c) => c == ConnectivityResult.none);
  }

  /// Put this first in anything that saves, so it stops right away with
  /// "You're offline." instead of waiting for the request to give up.
  static Future<void> check() async {
    if (!offline.value) return;
    await refresh(); // make sure, in case it just came back
    if (offline.value) throw const OfflineException();
  }

  /// A short reason to show after "Could not save …:".
  static String describe(Object error) => isProblem(error)
      ? (offline.value ? "You're offline." : 'No internet connection.')
      : '$error';

  /// Did this fail because the internet couldn't be reached? Also true when
  /// Wi-Fi is on but isn't giving you any internet.
  static bool isProblem(Object error) =>
      offline.value ||
      error is OfflineException ||
      error is TimeoutException ||
      error is ClientException ||
      error is AuthRetryableFetchException;
}
