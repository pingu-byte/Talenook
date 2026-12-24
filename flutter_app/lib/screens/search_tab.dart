import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../models/book.dart';
import '../services/book_search_service.dart';
import '../services/connection.dart';
import '../services/shelf_service.dart';
import '../widgets/book_cover.dart';
import '../widgets/offline_notice.dart';
import '../widgets/pill_tab_bar.dart';
import '../widgets/search_field.dart';
import 'book_page.dart';

/// Search tab: type a title or author, then add a result to a shelf.
class SearchTab extends StatefulWidget {
  const SearchTab({super.key});

  @override
  State<SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends State<SearchTab> {
  final _search = BookSearchService();
  final _shelves = ShelfService();
  final _controller = TextEditingController();

  Timer? _debounce;
  List<Book> _results = [];
  Set<String> _onShelf = {};
  bool _loading = false;
  String? _error;
  bool _offline = false; // the search failed because of the connection

  @override
  void initState() {
    super.initState();
    Connection.offline.addListener(_onConnection);
    _refreshOnShelf();
  }

  /// Shows or hides the offline page. Back online: search again.
  void _onConnection() {
    setState(() {});
    if (Connection.offline.value) return;
    _refreshOnShelf();
    if (_offline) _run(_controller.text);
  }

  /// Which results are already on a shelf (shown with a ✓).
  Future<void> _refreshOnShelf() async {
    try {
      final ids = await _shelves.shelvedBookIds();
      if (mounted) setState(() => _onShelf = ids);
    } catch (_) {
      // Not important enough to show an error.
    }
  }

  /// Opens the book page, then updates the ✓ marks in case you changed
  /// the shelf there.
  Future<void> _openBook(Book book) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => BookPage(book: book)));
    _refreshOnShelf();
  }

  @override
  void dispose() {
    Connection.offline.removeListener(_onConnection);
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Waits until you stop typing for a moment, then searches.
  void _onTyping(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _run(text));
  }

  /// The ✕ was pressed: forget the old search and its results.
  void _clear() {
    _debounce?.cancel();
    setState(() {
      _results = [];
      _offline = false;
      _error = null;
      _loading = false;
    });
  }

  Future<void> _run(String text) async {
    _debounce?.cancel(); // the enter button searches right away
    final query = text.trim();
    if (query.length < 2) {
      setState(() => _results = []);
      return;
    }
    setState(() {
      _loading = true;
      _offline = false;
      _error = null;
    });
    try {
      await Connection.check();
      final results = await _search.search(query);
      // Ignore old answers if you kept typing.
      if (!mounted || query != _controller.text.trim()) return;
      setState(() => _results = results);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _offline = Connection.isProblem(error);
        _error = _offline ? null : '${tr(context, 'Search failed:')} $error';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseShelf(Book book) async {
    final shelf = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(tr(context, 'Add to shelf')),
            ),
            for (final shelf in ShelfService.shelves)
              if (shelf != 'Not for me')
                ListTile(
                  leading: const Icon(Icons.bookmark_add_outlined),
                  title: Text(tr(context, shelf)),
                  onTap: () => Navigator.pop(context, shelf),
                ),
          ],
        ),
      ),
    );
    if (shelf == null) return;

    try {
      final added = await _shelves.addBook(book, shelf);
      if (!mounted) return;
      if (added) setState(() => _onShelf.add(book.id));
      _showMessage(
        added
            ? trf(context, 'Added to {shelf}.', {'shelf': tr(context, shelf)})
            : tr(context, 'This book is already on one of your shelves.'),
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage('${tr(context, 'Could not add the book:')} $error');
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SearchField(
            controller: _controller,
            hintText: tr(context, 'Search by title or author'),
            onChanged: _onTyping,
            onSearch: _run,
            onClear: _clear,
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
        if (_offline || (Connection.offline.value && _results.isEmpty))
          Expanded(
            child: OfflineView(
              message: tr(
                context,
                'Searching for new books needs the internet. Your shelves and notes still open offline.',
              ),
              onRetry: () async {
                await Connection.refresh();
                _run(_controller.text);
              },
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              // Scrolling the results also closes the keyboard.
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: withTabBarSpace(
                context,
                const EdgeInsets.fromLTRB(16, 0, 16, 16),
              ),
              itemCount: _results.length,
              itemBuilder: (context, index) {
                final book = _results[index];
                final onShelf = _onShelf.contains(book.id);
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(8),
                    onTap: () => _openBook(book),
                    leading: BookCover(url: book.coverUrl),
                    title: Text(book.title),
                    subtitle: Text(
                      [
                        if (book.author.isNotEmpty) book.author,
                        if (book.year != null) '${book.year}',
                      ].join(' · '),
                    ),
                    trailing: onShelf
                        ? Icon(
                            Icons.check_circle,
                            semanticLabel: tr(context, 'On a shelf'),
                          )
                        : IconButton(
                            tooltip: tr(context, 'Add to shelf'),
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: () => _chooseShelf(book),
                          ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
