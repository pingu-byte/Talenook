import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../services/connection.dart';

/// Small line above the tab bar while Wi-Fi and cellular are off.
/// Takes no space when you're online.
class OfflineBar extends StatelessWidget {
  const OfflineBar({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: Connection.offline,
      builder: (context, offline, _) {
        if (!offline) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.inverseSurface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 16,
                    color: colors.onInverseSurface,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      tr(
                        context,
                        "You're offline. Books and notes are read-only.",
                      ),
                      style: TextStyle(
                        color: colors.onInverseSurface,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shown in place of a page that can't work without a connection.
class OfflineView extends StatelessWidget {
  const OfflineView({required this.message, required this.onRetry, super.key});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              tr(context, 'No connection'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onRetry,
              child: Text(tr(context, 'Try again')),
            ),
          ],
        ),
      ),
    );
  }
}
