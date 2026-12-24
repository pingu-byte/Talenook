import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/book.dart';
import '../models/shelf_book.dart';
import 'connection.dart';
import 'local_copy.dart';

/// Saves books to the signed-in user's shelves (user_books table).
class ShelfService {
  static const shelves = ['Want to read', 'Reading', 'Read', 'Not for me'];

  final _db = Supabase.instance.client;

  String get _userId => _db.auth.currentUser!.id;

  /// Ids of books already on any of your shelves, to mark them in search.
  Future<Set<String>> shelvedBookIds() async {
    final rows = await _db
        .from('user_books')
        .select('books!inner(olid)')
        .eq('user_id', _userId);
    return {for (final row in rows) (row['books'] as Map)['olid'].toString()};
  }

  /// Adds the book to a shelf. Returns false if it was already on a shelf.
  Future<bool> addBook(Book book, String shelf) async {
    await Connection.check();
    final bookId = await _catalogId(book);

    final existing = await _db
        .from('user_books')
        .select('id')
        .eq('user_id', _userId)
        .eq('book_id', bookId)
        .maybeSingle();
    if (existing != null) return false;

    final today = DateTime.now().toIso8601String().substring(0, 10);
    final started = shelf == 'Reading' || shelf == 'Read';
    await _db.from('user_books').insert({
      'user_id': _userId,
      'book_id': bookId,
      'status': shelf,
      'pages': book.pages,
      'pages_read': shelf == 'Read' ? book.pages : 0,
      'started_on': started ? today : null,
      'finished_on': shelf == 'Read' ? today : null,
    });
    return true;
  }

  /// The book's id in the shared books table, adding it the first time.
  Future<int> _catalogId(Book book) async {
    final found = await _db
        .from('books')
        .select('id')
        .eq('olid', book.id)
        .maybeSingle();
    if (found != null) return (found['id'] as num).toInt();

    final added = await _db
        .from('books')
        .insert({
          'olid': book.id,
          'title': book.title,
          'author': book.author,
          'cover_url': book.coverUrl,
          'pages': book.pages,
          'year': book.year,
          'description': book.description,
        })
        .select('id')
        .single();
    return (added['id'] as num).toInt();
  }

  /// Everything on your shelves, newest first.
  Future<List<ShelfBook>> myBooks() async {
    final rows = await _db
        .from('user_books')
        .select(
          'id, status, pages_read, rating, notes, started_on, finished_on, '
          'books!inner(olid, title, author, cover_url, pages, year, description)',
        )
        .eq('user_id', _userId)
        .order('created_at', ascending: false);
    await LocalCopy.save('books', rows); // for reading offline
    return rows.map(ShelfBook.fromRow).toList();
  }

  /// Your shelves as last saved on this phone, or null if never saved.
  Future<List<ShelfBook>?> savedBooks() async {
    final rows = await LocalCopy.read('books');
    return rows?.map(ShelfBook.fromRow).toList();
  }

  /// Like [entryFor], from the copy on this phone.
  Future<ShelfBook?> savedEntryFor(Book book) async {
    for (final item in await savedBooks() ?? const <ShelfBook>[]) {
      if (item.book.id == book.id) return item;
    }
    return null;
  }

  /// Your shelf entry for this book, or null if it's not on a shelf.
  Future<ShelfBook?> entryFor(Book book) async {
    final row = await _db
        .from('user_books')
        .select(
          'id, status, pages_read, rating, notes, started_on, finished_on, '
          'books!inner(olid, title, author, cover_url, pages, year, description)',
        )
        .eq('user_id', _userId)
        .eq('books.olid', book.id)
        .maybeSingle();
    return row == null ? null : ShelfBook.fromRow(row);
  }

  /// Moves a book to another shelf and keeps its dates sensible.
  Future<void> moveBook(ShelfBook item, String shelf) async {
    await Connection.check();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final notStarted = shelf == 'Want to read';
    await _db
        .from('user_books')
        .update({
          'status': shelf,
          'pages_read': shelf == 'Read'
              ? item.book.pages
              : notStarted
              ? 0
              : item.pagesRead,
          'started_on': notStarted
              ? null
              : shelf == 'Not for me'
              ? item.startedOn
              : item.startedOn ?? today,
          'finished_on': shelf == 'Read' ? item.finishedOn ?? today : null,
        })
        .eq('id', item.id);
  }

  /// Saves your rating: 0 (not rated), or 0.5 to 5 in half steps.
  Future<void> rateBook(ShelfBook item, double rating) async {
    await Connection.check();
    await _db.from('user_books').update({'rating': rating}).eq('id', item.id);
  }

  /// Saves the page you're on. Also logs the pages read today, which the
  /// Dashboard will use for streaks and stats later.
  Future<void> updateProgress(ShelfBook item, int page) async {
    await Connection.check();
    final pages = item.book.pages;
    final newPage = pages > 0 ? page.clamp(0, pages) : page.clamp(0, 100000);
    await _db
        .from('user_books')
        .update({'pages_read': newPage})
        .eq('id', item.id);
    final read = newPage - item.pagesRead;
    if (read != 0) {
      await _db.from('reading_logs').insert({
        'user_id': _userId,
        'user_book_id': item.id,
        'pages': read,
      });
    }
  }

  /// Saves your one-line note (a quote or thought you loved). '' clears it.
  Future<void> saveNote(ShelfBook item, String note) async {
    await Connection.check();
    await _db
        .from('user_books')
        .update({'notes': note.trim()})
        .eq('id', item.id);
  }

  Future<void> removeBook(ShelfBook item) async {
    await Connection.check();
    await _db.from('user_books').delete().eq('id', item.id);
  }
}
