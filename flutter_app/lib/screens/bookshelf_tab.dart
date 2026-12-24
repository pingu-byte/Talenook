import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../models/shelf_book.dart';

import '../services/connection.dart';
import '../services/note_service.dart';
import '../services/shelf_service.dart';

import '../widgets/book_cover.dart';
import '../widgets/offline_notice.dart';
import '../widgets/pill_tab_bar.dart';
import '../widgets/reading_card.dart';
import '../widgets/search_field.dart';
import '../widgets/shelf_add_bar.dart';
import '../widgets/star_rating.dart';
import '../widgets/swipe_back.dart';
import '../widgets/swipe_to_remove.dart';
import '../widgets/talenook_app_bar.dart';

import 'book_page.dart';

/// My Bookshelf tab: your five shelves. Tap a shelf to open it (swipe
/// right to go back); use the ⋮ menu on a book to move it to another shelf or remove it.
class BookshelfTab extends StatefulWidget {
  const BookshelfTab({required this.reset, super.key});

  /// Changes when you tap the My Bookshelf tab: go back to all shelves and reload.
  final ValueListenable<int> reset;

  @override
  State<BookshelfTab> createState() => _BookshelfTabState();
}

class _BookshelfTabState extends State<BookshelfTab> {
  static const _icons = {
    'Want to read': '🔖',
    'Reading': '📖',
    'Read': '✅',
    'Not for me': '🚫',
  };

  final _service = ShelfService();
  bool _notesSaved = false; // notes copied to this phone since launch
  List<ShelfBook> _books = [];

  /// The open shelf's page, if one is open.
  SwipeBackPageRoute<void>? _shelfRoute;

  /// Ticks after every reload, so an open shelf page shows the new books.
  final _changed = ValueNotifier<int>(0);
  String _query = ''; // text in "Search books on your shelves"
  final _queryController = TextEditingController();
  bool _loading = true;
  String? _error;
  bool _offline = false; // _error is about the connection

  @override
  void initState() {
    super.initState();
    widget.reset.addListener(_onReset);
    Connection.offline.addListener(_onConnection);
    _start();
  }

  @override
  void dispose() {
    widget.reset.removeListener(_onReset);
    Connection.offline.removeListener(_onConnection);
    _queryController.dispose();
    _changed.dispose();
    super.dispose();
  }

  /// Shows the copy on this phone right away, then loads the latest.
  Future<void> _start() async {
    final saved = await _service.savedBooks();
    if (!mounted) return;
    if (saved != null) {
      setState(() {
        _books = saved;
        _loading = false;
      });
    }
    await _load();
  }

  /// Back online: get the latest.
  void _onConnection() {
    if (!Connection.offline.value) _load();
  }

  /// Once per launch: copy all your notes to this phone.
  Future<void> _saveNotes() async {
    if (_notesSaved) return;
    _notesSaved = true;
    try {
      await NoteService().saveAllOnPhone();
    } catch (_) {
      _notesSaved = false; // try again on the next load
    }
  }

  void _onReset() {
    // Close the open shelf (if any), like before.
    final route = _shelfRoute;
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
    _shelfRoute = null;
    _load();
  }

  /// Opens one shelf as its own page, so you can swipe right to go back.
  void _openShelf(String shelf) {
    final route = SwipeBackPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: const TalenookAppBar(),
        body: ValueListenableBuilder<int>(
          valueListenable: _changed,
          builder: (_, _, _) =>
              RefreshIndicator(onRefresh: _load, child: _oneShelf(shelf)),
        ),
      ),
    );
    _shelfRoute = route;
    Navigator.of(context).push(route);
  }

  /// Opens the book page, then reloads in case you changed the shelf there.
  Future<void> _openBook(ShelfBook item) async {
    await openPage<void>(context, BookPage(book: item.book));
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      await Connection.check();
      final books = await _service.myBooks();
      if (mounted) setState(() => _books = books);
      _saveNotes();
    } catch (error) {
      // Keep showing the books we have; the error is only for an empty page.
      if (mounted && _books.isEmpty) {
        setState(() {
          _offline = Connection.isProblem(error);
          _error = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
      if (mounted) _changed.value++;
    }
  }

  Future<void> _move(ShelfBook item, String shelf) async {
    try {
      await _service.moveBook(item, shelf);
      if (!mounted) return;
      _showMessage(
        trf(context, 'Moved to {shelf}.', {'shelf': tr(context, shelf)}),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _showMessage('${tr(context, 'Could not move the book:')} $error');
    }
  }

  Future<void> _rate(ShelfBook item, double rating) async {
    try {
      await _service.rateBook(item, rating);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _showMessage('${tr(context, 'Could not save the rating:')} $error');
    }
  }

  Future<void> _remove(ShelfBook item) async {
    try {
      await _service.removeBook(item);
      if (!mounted) return;
      _showMessage(
        trf(context, 'Removed "{title}".', {'title': item.book.title}),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _showMessage('${tr(context, 'Could not remove the book:')} $error');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _offline) {
      return OfflineView(
        message: tr(
          context,
          'Connect once to save your bookshelf on this phone. After that you can read it offline.',
        ),
        onRetry: _load,
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${tr(context, 'Could not load your bookshelf.')}\n$_error',
              textAlign: TextAlign.center,
            ),
            TextButton(onPressed: _load, child: Text(tr(context, 'Try again'))),
          ],
        ),
      );
    }
    return RefreshIndicator(onRefresh: _load, child: _allShelves());
  }

  /// The main page: search your shelves, Currently reading, then Shelves.
  Widget _allShelves() {
    final query = _query.trim().toLowerCase();
    final reading = _books.where((b) => b.shelf == 'Reading').toList();
    return ListView(
      padding: withTabBarSpace(context, const EdgeInsets.all(16)),
      children: [
        SearchField(
          controller: _queryController,
          hintText: tr(context, 'Search books on your shelves'),
          onChanged: (value) => setState(() => _query = value),
          onSearch: (value) => setState(() => _query = value),
          onClear: () => setState(() => _query = ''),
        ),
        if (query.isNotEmpty)
          ..._searchResults(query)
        else ...[
          if (_books.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                tr(
                  context,
                  'Your bookshelf is empty. Use Search to add your first book.',
                ),
              ),
            ),
          if (reading.isNotEmpty) ...[
            _sectionTitle(tr(context, 'Currently reading')),
            for (final item in reading)
              SwipeToRemove(
                key: ValueKey('swipe-${item.id}'),
                margin: const EdgeInsets.only(bottom: 12),
                onRemove: () => _remove(item),
                child: ReadingCard(
                  key: ValueKey('${item.id}:${item.pagesRead}'),
                  item: item,
                  onOpen: () => _openBook(item),
                  onSave: (page) => _saveProgress(item, page),
                  onRemove: () => _remove(item),
                ),
              ),
          ],
          _sectionTitle(tr(context, 'Shelves')),
          for (final shelf in ShelfService.shelves) _shelfCard(shelf),
        ],
      ],
    );
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(letterSpacing: 1.2, fontWeight: FontWeight.w700),
    ),
  );

  /// Books on any shelf whose title or author matches what you typed.
  List<Widget> _searchResults(String query) {
    final matches = _books
        .where(
          (b) =>
              b.book.title.toLowerCase().contains(query) ||
              b.book.author.toLowerCase().contains(query),
        )
        .toList();
    if (matches.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Text(tr(context, 'No books on your shelves match that.')),
        ),
      ];
    }
    return [
      const SizedBox(height: 12),
      for (final item in matches)
        Card(
          child: ListTile(
            onTap: () => _openBook(item),
            leading: BookCover(url: item.book.coverUrl),
            title: Text(item.book.title),
            subtitle: Text(
              '${item.book.author} · ${_icons[item.shelf] ?? ''} ${tr(context, item.shelf)}',
            ),
          ),
        ),
    ];
  }

  /// One shelf: overlapping covers, name, count and an arrow.
  Widget _shelfCard(String shelf) {
    final books = _books.where((b) => b.shelf == shelf).toList();
    final covers = books.take(3).toList();
    final count = books.length;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openShelf(shelf),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              SizedBox(
                width: 90,
                height: 78,
                child: Stack(
                  children: [
                    if (covers.isEmpty)
                      const BookCover(url: '', width: 52, height: 78)
                    else
                      for (var i = 0; i < covers.length; i++)
                        Positioned(
                          left: i * 18.0,
                          child: BookCover(
                            url: covers[i].book.coverUrl,
                            width: 52,
                            height: 78,
                          ),
                        ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_icons[shelf]} ${tr(context, shelf)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      trf(context, count == 1 ? '{n} book' : '{n} books', {
                        'n': '$count',
                      }),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveProgress(ShelfBook item, int page) async {
    try {
      await _service.updateProgress(item, page);
      if (!mounted) return;
      _showMessage(tr(context, 'Progress saved.'));
      await _load();
    } catch (error) {
      if (!mounted) return;
      _showMessage('${tr(context, 'Could not save your progress:')} $error');
    }
  }

  /// The books on one shelf.
  Widget _oneShelf(String shelf) {
    final books = _books.where((b) => b.shelf == shelf).toList();
    return ListView(
      padding: withTabBarSpace(context, const EdgeInsets.all(16)),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back),
            label: Text(tr(context, 'All shelves')),
          ),
        ),
        Text(
          '${_icons[shelf]} ${tr(context, shelf)}',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 12),
        ShelfAddBar(shelf: shelf, onAdded: _load),
        const SizedBox(height: 12),
        if (books.isEmpty) Text(tr(context, 'No books on this shelf yet.')),
        for (final item in books)
          SwipeToRemove(
            key: ValueKey('swipe-${item.id}'),
            margin: const EdgeInsets.symmetric(vertical: 4),
            onRemove: () => _remove(item),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                contentPadding: const EdgeInsets.all(8),
                onTap: () => _openBook(item),
                leading: BookCover(url: item.book.coverUrl),
                title: Text(item.book.title),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.book.author),
                    // Rate books you finished or decided against.
                    if (shelf == 'Read' || shelf == 'Not for me')
                      StarRating(
                        rating: item.rating,
                        onChanged: (value) => _rate(item, value),
                      ),
                  ],
                ),
                trailing: PopupMenuButton<String>(
                  tooltip: tr(context, 'Move or remove'),
                  onSelected: (choice) =>
                      choice == 'remove' ? _remove(item) : _move(item, choice),
                  itemBuilder: (context) => [
                    for (final other in ShelfService.shelves)
                      if (other != shelf)
                        PopupMenuItem(
                          value: other,
                          child: Text(
                            trf(context, 'Move to {shelf}', {
                              'shelf': '${_icons[other]} ${tr(context, other)}',
                            }),
                          ),
                        ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(tr(context, 'Remove')),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
