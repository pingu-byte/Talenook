import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/shelf_book.dart';
import '../screens/readers_notes_page.dart';
import '../screens/share_thoughts_page.dart';
import '../services/connection.dart';
import 'swipe_back.dart';

/// "Community" at the bottom of the book page, for books on
/// Reading, Read or Not for me. Two rows, each opening its own page.
class CommunityCard extends StatelessWidget {
  const CommunityCard({required this.entry, super.key});

  /// Your shelf entry for the book.
  final ShelfBook entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              children: [
                Icon(Icons.forum_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text(
                  tr(context, 'Community'),
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              tr(context, 'Quiet thoughts from other readers, by page'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ),
          _row(
            context,
            icon: Icons.auto_stories_outlined,
            title: tr(context, "Readers' notes"),
            page: ReadersNotesPage(entry: entry),
          ),
          Divider(
            height: 1,
            indent: 16,
            endIndent: 16,
            color: theme.colorScheme.outlineVariant,
          ),
          _row(
            context,
            icon: Icons.chat_bubble_outline,
            title: tr(context, 'Share your thoughts'),
            page: ShareThoughtsPage(entry: entry),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Widget page,
  }) {
    // Other readers' notes aren't saved on the phone, so this needs internet.
    return ValueListenableBuilder<bool>(
      valueListenable: Connection.offline,
      builder: (context, offline, _) => ListTile(
        enabled: !offline,
        leading: Icon(icon),
        title: Text(title),
        subtitle: offline ? Text(tr(context, 'Needs a connection')) : null,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openPage<void>(context, page),
      ),
    );
  }
}
