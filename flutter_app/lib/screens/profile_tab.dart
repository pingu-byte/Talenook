import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/profile.dart';
import '../services/profile_service.dart';
import '../services/app_settings.dart';
import '../services/connection.dart';
import '../services/save_queue.dart';
import '../widgets/offline_notice.dart';
import '../widgets/pill_tab_bar.dart';

/// Profile tab: photo, name, email, settings (language and
/// dark mode), sign out and delete account.
class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  final _service = ProfileService();
  Profile? _profile;
  String? _error;
  bool _offline = false; // _error is about the connection

  @override
  void initState() {
    super.initState();
    Connection.offline.addListener(_onConnection);
    _load();
  }

  @override
  void dispose() {
    Connection.offline.removeListener(_onConnection);
    super.dispose();
  }

  /// Back online: get the latest.
  void _onConnection() {
    if (!Connection.offline.value) _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    // The copy on this phone first, then the latest.
    final saved = await _service.loadSaved();
    if (mounted && _profile == null) setState(() => _profile = saved);
    try {
      await Connection.check();
      final profile = await _service.load();
      if (mounted) setState(() => _profile = profile);
    } catch (error) {
      if (mounted && _profile == null) {
        setState(() {
          _offline = Connection.isProblem(error);
          _error = '$error';
        });
      }
    }
  }

  Future<void> _save({
    String? displayName,
    int? readingGoal,
    String? language,
    String? theme,
    bool? tabLabels,
    bool quiet = false,
  }) async {
    final before = _profile;
    if (before == null) return;
    void show(Profile profile) {
      ProfileService.applySettings(profile);
      if (mounted) setState(() => _profile = profile);
    }

    try {
      // Known to be offline: say so without changing anything.
      if (Connection.offline.value) await Connection.check();
      // Change the screen first, then save.
      show(
        before.copyWith(
          displayName: displayName?.trim(),
          readingGoal: readingGoal,
          language: language,
          theme: theme,
          tabLabels: tabLabels,
        ),
      );
      if (!quiet && mounted) _showMessage(tr(context, 'Saved.'));
      await SaveQueue.add(
        () => _service.save(
          displayName: displayName,
          readingGoal: readingGoal,
          language: language,
          theme: theme,
          tabLabels: tabLabels,
        ),
      );
    } catch (error) {
      show(before);
      _showMessage('Could not save: ${Connection.describe(error)}');
    }
  }

  Future<void> _editName() async {
    final name = await _ask(tr(context, 'Your name'), _profile!.displayName);
    if (name != null && name.trim().isNotEmpty) {
      await _save(displayName: name);
    }
  }

  /// Small pop-up with one text field. Returns null if cancelled.
  Future<String?> _ask(String title, String initial, {bool number = false}) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: number ? TextInputType.number : TextInputType.text,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr(context, 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(tr(context, 'Save')),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteAccount() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr(context, 'Delete your account?')),
        content: Text(
          tr(
            context,
            'This permanently deletes your account, shelves, ratings and notes. It cannot be undone.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(context, 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(tr(context, 'Delete')),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await _service.deleteAccount();
      // The sign-in screen appears automatically (AuthGate in main.dart).
    } catch (error) {
      _showMessage('Could not delete your account: $error');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_error != null && _offline) {
      return OfflineView(
        message: tr(context, 'Your profile will show when you\'re online.'),
        onRetry: _load,
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${tr(context, 'Could not load your profile.')}\n$_error',
              textAlign: TextAlign.center,
            ),
            TextButton(onPressed: _load, child: Text(tr(context, 'Try again'))),
          ],
        ),
      );
    }
    final profile = _profile;
    if (profile == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final colors = Theme.of(context).colorScheme;
    final name = profile.displayName.isEmpty
        ? tr(context, 'Reader')
        : profile.displayName;
    final photo = profile.avatarUrl;

    return ListView(
      padding: withTabBarSpace(context, const EdgeInsets.all(16)),
      children: [
        // Photo (Google) or the first letter of the name.
        Center(
          child: CircleAvatar(
            radius: 40,
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
            backgroundImage: photo != null ? NetworkImage(photo) : null,
            child: photo == null
                ? Text(
                    name[0].toUpperCase(),
                    style: const TextStyle(fontSize: 32),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          name,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(_service.email, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: Text(tr(context, 'Name')),
                subtitle: Text(name),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _editName,
              ),
            ],
          ),
        ),
        _sectionTitle(tr(context, 'Settings')),
        Card(
          child: Column(
            children: [
              if (AppSettings.koreanEnabled)
                ListTile(
                  leading: const Icon(Icons.language),
                  title: Text(tr(context, 'Language')),
                  // The buttons go under the label, full width, so the
                  // word "Language" never has to wrap.
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: 'system',
                            label: Text(tr(context, 'Auto')),
                          ),
                          const ButtonSegment(
                            value: 'en',
                            label: Text('English'),
                          ),
                          const ButtonSegment(value: 'ko', label: Text('한국어')),
                        ],
                        selected: {profile.language},
                        onSelectionChanged: (choice) =>
                            _save(language: choice.first, quiet: true),
                      ),
                    ),
                  ),
                ),
              SwitchListTile(
                secondary: const Icon(Icons.dark_mode_outlined),
                title: Text(tr(context, 'Dark mode')),
                value: profile.theme == 'dark',
                onChanged: (on) =>
                    _save(theme: on ? 'dark' : 'light', quiet: true),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.label_outline),
                title: Text(tr(context, 'Show tab names')),
                subtitle: Text(tr(context, 'Off shows icons only.')),
                value: profile.tabLabels,
                onChanged: (on) => _save(tabLabels: on, quiet: true),
              ),
            ],
          ),
        ),
        _sectionTitle(tr(context, 'Account')),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.logout),
                title: Text(tr(context, 'Sign out')),
                onTap: _service.signOut,
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: colors.error),
                title: Text(
                  tr(context, 'Delete account'),
                  style: TextStyle(color: colors.error),
                ),
                onTap: _deleteAccount,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
