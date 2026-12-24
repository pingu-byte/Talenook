import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/profile.dart';
import 'app_settings.dart';
import 'connection.dart';
import 'local_copy.dart';

/// Reads and saves the signed-in user's row in the profiles table.
/// Row Level Security makes sure this can only ever touch your own row.
class ProfileService {
  final _db = Supabase.instance.client;

  String get _userId => _db.auth.currentUser!.id;
  String get email => _db.auth.currentUser?.email ?? '';

  Future<Profile> load() async {
    final row = await _db.from('profiles').select().eq('id', _userId).single();
    await LocalCopy.save('profile', [row]); // for reading offline
    return Profile.fromRow(row);
  }

  /// Your profile as last saved on this phone, or null if never saved.
  Future<Profile?> loadSaved() async {
    final rows = await LocalCopy.read('profile');
    return rows == null || rows.isEmpty ? null : Profile.fromRow(rows.first);
  }

  Future<Profile> save({
    String? displayName,
    int? readingGoal,
    String? language,
    String? theme,
    bool? tabLabels,
  }) async {
    await Connection.check();
    final row = await _db
        .from('profiles')
        .update({
          'display_name': ?displayName?.trim(),
          'reading_goal': ?readingGoal,
          'language': ?language,
          'theme': ?theme,
          'tab_labels': ?tabLabels,
        })
        .eq('id', _userId)
        .select()
        .single();
    await LocalCopy.save('profile', [row]);
    return Profile.fromRow(row);
  }

  /// Loads your saved language and dark mode and applies them to the app.
  Future<void> applySavedSettings() async {
    // The copy on this phone first: right away, and it works offline.
    final saved = await loadSaved();
    if (saved != null) applySettings(saved);
    if (Connection.offline.value) return;
    final profile = await load();
    applySettings(profile);
  }

  static void applySettings(Profile profile) {
    AppSettings.language.value = AppSettings.resolveLanguage(profile.language);
    AppSettings.themeMode.value = profile.theme == 'dark'
        ? ThemeMode.dark
        : ThemeMode.light;
    AppSettings.tabLabels.value = profile.tabLabels;
  }

  Future<void> signOut() async {
    await LocalCopy.clear();
    try {
      await _db.auth.signOut();
    } catch (_) {
      // Offline: still signed out on this phone.
    }
    // Back to the defaults on the sign-in screen.
    AppSettings.language.value = AppSettings.phoneLanguage();
    AppSettings.themeMode.value = ThemeMode.light;
    AppSettings.tabLabels.value = true;
  }

  /// Permanently deletes the account and all its shelves (Apple requires this).
  Future<void> deleteAccount() async {
    await Connection.check();
    await _db.rpc('delete_my_account');
    await LocalCopy.clear();
    await _db.auth.signOut(scope: SignOutScope.local);
    AppSettings.language.value = AppSettings.phoneLanguage();
    AppSettings.themeMode.value = ThemeMode.light;
    AppSettings.tabLabels.value = true;
  }
}
