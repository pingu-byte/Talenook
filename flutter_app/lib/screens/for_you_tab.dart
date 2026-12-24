import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/book.dart';
import '../services/connection.dart';
import '../services/recommend_service.dart';
import '../services/taste_model.dart';
import '../widgets/book_cover.dart';
import '../widgets/offline_notice.dart';
import '../widgets/pill_tab_bar.dart';
import 'book_page.dart';

/// For you tab.
///
/// Fewer than 8 rated books: a "Rate more books" card with a progress bar
/// (x / 8) and a button to My Bookshelf.
/// 8 or more: rows of picks ranked by a model that learned your taste from
/// your ratings. New picks on every launch, pull down, or "Refresh picks".
class ForYouTab extends StatefulWidget {
  const ForYouTab({required this.onRateBooks, required this.opened, super.key});

  /// Goes to My Bookshelf (from the "Rate more books" card).
  final VoidCallback onRateBooks;

  /// Ticks each time you open the For you tab, so the card can update
  /// after you've rated more books.
  final ValueListenable<int> opened;

  @override
  State<ForYouTab> createState() => _ForYouTabState();
}

class _ForYouTabState extends State<ForYouTab> {
  final _service = RecommendService();
  ForYouFeed? _feed; // null while loading
  String? _error;
  bool _offline = false; // _error is about the connection

  @override
  void initState() {
    super.initState();
    widget.opened.addListener(_onOpened);
    Connection.offline.addListener(_onConnection);
    _load();
  }

  @override
  void dispose() {
    widget.opened.removeListener(_onOpened);
    Connection.offline.removeListener(_onConnection);
    super.dispose();
  }

  /// Back on the tab while the "Rate more books" card is showing: check
  /// again, maybe you've rated enough books now.
  void _onOpened() {
    if (_feed?.needsRatings ?? false) _load();
  }

  /// Back online and nothing to show yet: get picks now.
  void _onConnection() {
    if (!Connection.offline.value && _error != null) _load();
  }

  Future<void> _load() async {
    // Offline: keep the picks you already have on screen.
    if (Connection.offline.value && _feed != null) return;
    setState(() {
      _feed = null;
      _error = null;
    });
    try {
      await Connection.check();
      final feed = await _service.forYou();
      if (mounted) setState(() => _feed = feed);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _offline = Connection.isProblem(error);
        _error = '$error';
      });
    }
  }

  Future<void> _open(Book book) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => BookPage(book: book)));
  }

  @override
  Widget build(BuildContext context) {
    final feed = _feed;
    if (_error != null && _offline) {
      return OfflineView(
        message: tr(context, 'New picks need the internet.'),
        onRetry: _load,
      );
    }
    if (_error != null) {
      return _Message(
        text: '${tr(context, 'Could not load picks for you.')}\n$_error',
        onRetry: _load,
      );
    }
    if (feed == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(tr(context, 'Finding books for you...')),
          ],
        ),
      );
    }
    if (feed.needsRatings) {
      return _RateMoreCard(
        rated: feed.ratedCount,
        onRateBooks: widget.onRateBooks,
      );
    }
    if (feed.rows.isEmpty) {
      return _Message(
        text: tr(
          context,
          'Put a few books you liked on Read and rate them, and picks for you will show up here.',
        ),
        onRetry: _load,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: withTabBarSpace(
          context,
          const EdgeInsets.symmetric(vertical: 8),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              _caption(feed),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          for (final row in feed.rows) _row(row),
          Center(
            child: TextButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: Text(tr(context, 'Refresh picks')),
            ),
          ),
        ],
      ),
    );
  }

  /// One line under the tab saying how the picks were ranked.
  String _caption(ForYouFeed feed) {
    final model = feed.model;
    if (model != null) {
      return trf(
        context,
        'Ranked by a model trained on your {n} ratings (typical error ±{mae}★).',
        {'n': '${feed.ratedCount}', 'mae': model.looError.toStringAsFixed(1)},
      );
    }
    return tr(
      context,
      'Ranked by similarity. Predicted ratings appear once they beat a simple guess.',
    );
  }

  /// One row: a title, then covers you can scroll sideways.
  Widget _row(RecRow row) {
    final title = switch (row.kind) {
      'top' => tr(context, 'Top picks for you'),
      'because' => trf(context, 'Because you liked {name}', {'name': row.name}),
      'author' => trf(context, 'More by {name}', {'name': row.name}),
      'discover' => tr(context, 'New authors for you'),
      _ => trf(context, 'More in {name}', {'name': row.name}),
    };
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(title, style: textTheme.titleMedium),
          ),
          SizedBox(
            height: 230,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: row.picks.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final pick = row.picks[index];
                return SizedBox(
                  width: 100,
                  child: InkWell(
                    onTap: () => _open(pick.book),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BookCover(
                          url: pick.book.coverUrl,
                          width: 100,
                          height: 150,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          pick.book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                        if (pick.predicted != null)
                          Text(
                            '★ ${pick.predicted!.toStringAsFixed(1)}',
                            style: textTheme.labelSmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown until you've rated enough books for the model to learn from.
class _RateMoreCard extends StatelessWidget {
  const _RateMoreCard({required this.rated, required this.onRateBooks});

  final int rated;
  final VoidCallback onRateBooks;

  @override
  Widget build(BuildContext context) {
    const goal = TasteModel.minRatings;
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome,
                  size: 40,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  tr(context, 'Rate more books'),
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  tr(
                    context,
                    'Rate books you have read, and picks made for your taste will show up here.',
                  ),
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: (rated / goal).clamp(0, 1).toDouble(),
                    minHeight: 8,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${rated.clamp(0, goal)} / $goal',
                  style: theme.textTheme.labelMedium,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onRateBooks,
                  icon: const Icon(Icons.star_outline),
                  label: Text(tr(context, 'Rate books')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 48),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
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
