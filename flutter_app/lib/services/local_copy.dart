import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A copy of your shelves, notes and profile kept on this phone, so you can
/// read them without a connection. Supabase stays the real one: this is
/// replaced every time the app loads fresh data.
class LocalCopy {
  LocalCopy._();

  static const _names = ['books', 'notes', 'profile'];

  /// Each account has its own copy.
  static String? _key(String name) {
    final id = Supabase.instance.client.auth.currentUser?.id;
    return id == null ? null : 'local_copy.$id.$name';
  }

  static Future<void> save(String name, List<Map<String, dynamic>> rows) async {
    final key = _key(name);
    if (key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(rows));
    } catch (_) {
      // Only a copy: never let it get in the way of the real data.
    }
  }

  static Future<void> _lastUpdate = Future.value();

  /// Changes part of the saved rows, one update at a time.
  static Future<void> update(
    String name,
    List<Map<String, dynamic>> Function(List<Map<String, dynamic>> saved)
    change,
  ) => _lastUpdate = _lastUpdate.then(
    (_) async => save(name, change(await read(name) ?? [])),
  );

  /// The saved rows, or null if nothing was saved on this phone yet.
  static Future<List<Map<String, dynamic>>?> read(String name) async {
    final key = _key(name);
    if (key == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final text = prefs.getString(key);
      if (text == null) return null;
      return (jsonDecode(text) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return null;
    }
  }

  /// Removes this account's copy from the phone (sign out, delete account).
  static Future<void> clear() async {
    final keys = [for (final name in _names) _key(name)];
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in keys) {
        if (key != null) await prefs.remove(key);
      }
    } catch (_) {}
  }
}
