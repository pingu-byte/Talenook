import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../models/book.dart';
import '../services/book_search_service.dart';
import '../services/connection.dart';
import '../services/shelf_service.dart';
import 'book_cover.dart';
import 'search_field.dart';

/// Search bar inside a shelf: type a title or author and tap a result to
/// add it straight to this shelf.
class ShelfAddBar extends StatefulWidget {
  const ShelfAddBar({required this.shelf, required this.onAdded, super.key});

  /// The shelf books get added to, e.g. 'Want to read'.
  final String shelf;

  /// Called after a book was added, so the shelf can reload.
  final VoidCallback onAdded;

  @override
  State<ShelfAddBar> createState() => _ShelfAddBarState();
}

class _ShelfAddBarState extends State<ShelfAddBar> {
  final _search = BookSearchService();
  final _shelves = ShelfService();
  final _controller = TextEditingController();

  Timer? _debounce;
  List<Book> _results = [];
  bool _loading = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Waits until you stop typing for a moment, then searches.
  void _onTyping(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _run(text));
  }

  Future<void> _run(String text) async {
    _debounce?.cancel(); // the enter button searches right away
    final query = text.trim();
    if (query.length < 2) {
      setState(() => _results = []);
      return;
    }
    setState(() => _loading = true);
    try {
      await Connection.check();
      final results = await _search.search(query);
      // Ignore old answers if you kept typing.
      if (!mounted || query != _controller.text.trim()) return;
      setState(() => _results = results.take(6).toList());
    } catch (error) {
      _showMessage('${tr(context, 'Search failed:')} $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add(Book book) async {
    try {
      final added = await _shelves.addBook(book, widget.shelf);
      if (!mounted) return;
      _showMessage(
        added
            ? trf(context, 'Added "{title}" to {shelf}.', {
                'title': book.title,
                'shelf': tr(context, widget.shelf),
              })
            : tr(context, 'This book is already on one of your shelves.'),
      );
      if (added) {
        _controller.clear();
        setState(() => _results = []);
        widget.onAdded();
      }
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
        SearchField(
          controller: _controller,
          prefixIcon: Icons.add,
          hintText: trf(context, 'Add a book to {shelf}', {
            'shelf': tr(context, widget.shelf),
          }),
          onChanged: _onTyping,
          onSearch: _run,
          onClear: () {
            _debounce?.cancel();
            setState(() {
              _results = [];
              _loading = false;
            });
          },
        ),
        if (_loading) const LinearProgressIndicator(),
        // Results drop down right under the search bar.
        if (_results.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 4),
            child: Column(
              children: [
                for (final book in _results)
                  ListTile(
                    leading: BookCover(
                      url: book.coverUrl,
                      width: 32,
                      height: 48,
                    ),
                    title: Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        if (book.author.isNotEmpty) book.author,
                        if (book.year != null) '${book.year}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.add_circle_outline),
                    onTap: () => _add(book),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
