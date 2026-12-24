import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../models/book.dart';
import '../models/book_details.dart';
import '../models/shelf_book.dart';

import '../services/book_details_service.dart';
import '../services/connection.dart';
import '../services/shelf_service.dart';

import '../widgets/book_cover.dart';
import '../widgets/book_notes_section.dart';
import '../widgets/pill_tab_bar.dart';
import '../widgets/progress_card.dart';
import '../widgets/star_rating.dart';
import '../widgets/buy_card.dart';
import '../widgets/community_card.dart';

/// Layout switch: true = cover on top and everything centered,
/// false = cover on the left with the text beside it.
const centerBookInfo = false;

/// Everything about one book, plus your shelf and rating for it.
/// Opened by tapping a book in Search or My Bookshelf.
class BookPage extends StatefulWidget {
  const BookPage({required this.book, super.key});

  final Book book;

  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  static const _icons = {
    'Want to read': '🔖',
    'Reading': '📖',
    'Read': '✅',
    'Not for me': '🚫',
  };

  final _shelves = ShelfService();
  late final Future<BookDetails> _details = BookDetailsService().load(
    widget.book,
  );

  ShelfBook? _entry; // your shelf entry, null = not on a shelf
  bool _loadingEntry = true;
  bool _busy = false;
  bool _showFullDescription = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  /// Shows the copy on this phone right away, then loads the latest.
  Future<void> _start() async {
    final saved = await _shelves.savedEntryFor(widget.book);
    if (!mounted) return;
    if (saved != null) {
      setState(() {
        _entry = saved;
        _loadingEntry = false;
      });
    }
    await _loadEntry();
  }

  Future<void> _loadEntry() async {
    try {
      await Connection.check();
      final entry = await _shelves.entryFor(widget.book);
      if (mounted) setState(() => _entry = entry);
    } catch (error) {
      if (!mounted) return;
      // Offline: the saved copy is already showing, so nothing to say.
      if (Connection.isProblem(error)) return;
      _showMessage('${tr(context, 'Could not load your shelf:')} $error');
    } finally {
      if (mounted) setState(() => _loadingEntry = false);
    }
  }

  /// Runs a shelf change, then reloads your entry so the page is up to date.
  Future<void> _change(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _loadEntry();
      _showMessage(done);
    } catch (error) {
      if (!mounted) return;
      _showMessage('${tr(context, 'Something went wrong:')} $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setShelf(String shelf) {
    final entry = _entry;
    _change(
      () => entry == null
          ? _shelves.addBook(widget.book, shelf)
          : _shelves.moveBook(entry, shelf),
      trf(context, entry == null ? 'Added to {shelf}.' : 'Moved to {shelf}.', {
        'shelf': tr(context, shelf),
      }),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.book.title, overflow: TextOverflow.ellipsis),
      ),
      body: FutureBuilder<BookDetails>(
        future: _details,
        builder: (context, snapshot) {
          // Show what we already know while the rest loads.
          final details = snapshot.data ?? const BookDetails();
          return SingleChildScrollView(
            padding: withTabBarSpace(context, const EdgeInsets.all(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(details),
                if (snapshot.connectionState != ConnectionState.done)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      tr(
                        context,
                        Connection.isProblem(snapshot.error!)
                            ? 'More details will show when you\'re online.'
                            : 'Some details could not be loaded.',
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                _yourShelf(),
                // Currently reading: update your page right here.
                if (_entry?.shelf == 'Reading') ...[
                  const SizedBox(height: 12),
                  ProgressCard(
                    key: ValueKey(
                      'progress-${_entry!.id}-${_entry!.pagesRead}',
                    ),
                    item: _entry!,
                    busy: _busy,
                    onSave: (page) => _change(
                      () => _shelves.updateProgress(_entry!, page),
                      tr(context, 'Progress saved.'),
                    ),
                  ),
                ],
                if (_entry != null) ...[
                  const SizedBox(height: 12),
                  BookNotesSection(
                    key: ValueKey('notes-${_entry!.id}'),
                    userBookId: _entry!.id,
                  ),
                ],
                // Only for books you might still buy: not on a shelf yet,
                // or on Want to read.
                if (!_loadingEntry &&
                    (_entry == null || _entry!.shelf == 'Want to read')) ...[
                  const SizedBox(height: 16),
                  BuyCard(
                    title: widget.book.title,
                    author: widget.book.author,
                    isbn: details.isbn,
                  ),
                ],
                const SizedBox(height: 16),
                _facts(details),
                if (details.averageRating != null &&
                    details.ratingsCount > 0) ...[
                  const SizedBox(height: 16),
                  _readersRating(details),
                ],
                if (details.categories.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: centerBookInfo
                        ? WrapAlignment.center
                        : WrapAlignment.start,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final category in details.categories)
                        Chip(label: Text(category)),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                _description(
                  details,
                  snapshot.connectionState == ConnectionState.done,
                ),
                // Community, at the very bottom: for books you've started.
                if (_entry != null &&
                    const [
                      'Reading',
                      'Read',
                      'Not for me',
                    ].contains(_entry!.shelf)) ...[
                  const SizedBox(height: 24),
                  CommunityCard(
                    key: ValueKey('community-${_entry!.id}-${_entry!.shelf}'),
                    entry: _entry!,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _header(BookDetails details) {
    final text = Theme.of(context).textTheme;
    final authors = details.authors.isNotEmpty
        ? details.authors.join(', ')
        : widget.book.author;
    final cover = BookCover(
      url: details.coverUrl ?? widget.book.coverUrl,
      width: centerBookInfo ? 140 : 110,
      height: centerBookInfo ? 210 : 165,
    );
    final align = centerBookInfo ? TextAlign.center : TextAlign.start;
    final titles = Column(
      crossAxisAlignment: centerBookInfo
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(widget.book.title, style: text.headlineSmall, textAlign: align),
        if (details.subtitle != null)
          Text(details.subtitle!, style: text.titleSmall, textAlign: align),
        const SizedBox(height: 6),
        Text(
          authors.isEmpty ? tr(context, 'Unknown author') : authors,
          style: text.titleMedium,
          textAlign: align,
        ),
      ],
    );
    if (centerBookInfo) {
      return Column(children: [cover, const SizedBox(height: 14), titles]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        cover,
        const SizedBox(width: 16),
        Expanded(child: titles),
      ],
    );
  }

  /// Your shelf for this book: pick a shelf, rate it, or remove it.
  Widget _yourShelf() {
    if (_loadingEntry) return const SizedBox.shrink();
    final entry = _entry;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: centerBookInfo
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Text(
              tr(context, entry == null ? 'Add to a shelf' : 'On your shelf'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: centerBookInfo
                  ? WrapAlignment.center
                  : WrapAlignment.start,
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final shelf in ShelfService.shelves)
                  ChoiceChip(
                    label: Text('${_icons[shelf] ?? ''} ${tr(context, shelf)}'),
                    selected: entry?.shelf == shelf,
                    onSelected: _busy
                        ? null
                        : (_) {
                            if (entry?.shelf != shelf) _setShelf(shelf);
                          },
                  ),
              ],
            ),
            if (entry != null &&
                (entry.shelf == 'Read' || entry.shelf == 'Not for me')) ...[
              const SizedBox(height: 12),
              Text(tr(context, 'Your rating')),
              StarRating(
                rating: entry.rating,
                size: 32,
                onChanged: (value) => _change(
                  () => _shelves.rateBook(entry, value),
                  value == 0
                      ? tr(context, 'Rating cleared.')
                      : trf(context, 'Rated {stars} ★.', {'stars': '$value'}),
                ),
              ),
            ],
            if (entry != null)
              Align(
                alignment: centerBookInfo
                    ? Alignment.center
                    : Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _change(
                          () => _shelves.removeBook(entry),
                          tr(context, 'Removed from your shelves.'),
                        ),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(tr(context, 'Remove')),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Published, publisher, pages, language, ISBN: whatever is known.
  Widget _facts(BookDetails details) {
    final published =
        details.publishedDate ??
        (widget.book.year == null ? null : '${widget.book.year}');
    final pages =
        details.pages ?? (widget.book.pages > 0 ? widget.book.pages : null);
    final rows = <(String, String)>[
      if (published != null) (tr(context, 'Published'), published),
      if (details.publisher != null)
        (tr(context, 'Publisher'), details.publisher!),
      if (pages != null) (tr(context, 'Pages'), '$pages'),
      if (details.language != null)
        (tr(context, 'Language'), details.language!.toUpperCase()),
      if (details.isbn != null) ('ISBN', details.isbn!),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Centered: labels end and values start at the middle line.
                centerBookInfo
                    ? Expanded(
                        child: Text(
                          label,
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      )
                    : SizedBox(
                        width: 100,
                        child: Text(
                          label,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                if (centerBookInfo) const SizedBox(width: 12),
                Expanded(child: SelectableText(value)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _readersRating(BookDetails details) {
    final average = details.averageRating!;
    final stars = StarRating(rating: (average * 2).round() / 2, size: 20);
    final label = Text(
      trf(context, '{average} from {count} ratings on {source}', {
        'average': average.toStringAsFixed(1),
        'count': '${details.ratingsCount}',
        'source': details.ratingSource ?? '',
      }),
      textAlign: centerBookInfo ? TextAlign.center : TextAlign.start,
    );
    if (centerBookInfo) {
      return Column(children: [stars, const SizedBox(height: 4), label]);
    }
    return Row(
      children: [
        stars,
        const SizedBox(width: 8),
        Expanded(child: label),
      ],
    );
  }

  Widget _description(BookDetails details, bool loaded) {
    final description = details.description ?? widget.book.description ?? '';
    if (description.isEmpty) {
      return loaded
          ? Text(tr(context, 'No description available for this book.'))
          : const SizedBox.shrink();
    }
    final long = description.length > 500;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(context, 'About this book'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          description,
          maxLines: long && !_showFullDescription ? 8 : null,
          overflow: long && !_showFullDescription ? TextOverflow.fade : null,
        ),
        if (long)
          TextButton(
            onPressed: () =>
                setState(() => _showFullDescription = !_showFullDescription),
            child: Text(
              tr(context, _showFullDescription ? 'Show less' : 'Show more'),
            ),
          ),
      ],
    );
  }
}
