import 'connection.dart';

/// Sends your changes to Supabase one after another, in the order you made
/// them, while the screen already shows the result.
class SaveQueue {
  SaveQueue._();

  static Future<void> _last = Future.value();
  static int _waiting = 0;

  /// true while something is still being saved.
  static bool get busy => _waiting > 0;

  /// Finishes when everything asked for so far is saved (or has failed).
  static Future<void> get idle => busy ? _last : Future.value();

  /// Runs [save] after the ones before it. Gives up after 15 seconds, so a
  /// bad connection can't block everything behind it.
  static Future<T> add<T>(Future<T> Function() save) {
    final before = idle;
    _waiting++;
    final result = before.then((_) async {
      try {
        await Connection.check();
        return await save().timeout(const Duration(seconds: 15));
      } finally {
        _waiting--;
      }
    });
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }
}
