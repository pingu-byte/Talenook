import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/book.dart';
import '../models/shelf_book.dart';
import 'connection.dart';
import 'save_queue.dart';
import 'shelf_service.dart';

/// The books on your shelves, shared by every screen.
///
/// Changes show right away: [books] is updated first and Supabase after. If
/// saving fails, the book goes back to how it was and the method throws, so
/// the screen can say so.
class ShelfStore {
  ShelfStore._();

  /// Newest first. null until they have been loaded.
  static final books = ValueNotifier<List<ShelfBook>?>(null);

  static final _service = ShelfService();
  static String? _owner; // whose books these are
  static int _changes = 0; // counts your changes

  /// A book you just added gets a temporary id (below 0) until Supabase
  /// gives it the real one. This maps one to the other.
  static final _realIds = <int, int>{};
  static int _nextTemporaryId = -1;

  /// Loads the copy on this phone, if nothing is loaded yet.
  static Future<void> start() async {
    _checkOwner();
    if (books.value != null) return;
    final saved = await _service.savedBooks();
    if (saved != null && books.value == null) books.value = saved;
  }

  /// Gets the latest from Supabase.
  static Future<void> refresh() async {
    _checkOwner();
    await Connection.check();
    while (true) {
      await SaveQueue.idle;
      final before = _changes;
      final owner = _owner;
      final latest = await _service.myBooks();
      if (owner != _owner) return; // signed out meanwhile
      // You changed something while this was loading: what came back is
      // already old, so ask again.
      if (before != _changes || SaveQueue.busy) continue;
      books.value = latest;
      return;
    }
  }

  /// Someone else signed in: forget the previous account's books.
  static void _checkOwner() {
    final id = Supabase.instance.client.auth.currentUser?.id;
    if (id == _owner) return;
    _owner = id;
    _realIds.clear();
    books.value = null;
  }

  /// Your shelf entry for this book, or null if it's not on a shelf.
  static ShelfBook? entryFor(Book book) {
    for (final item in books.value ?? const <ShelfBook>[]) {
      if (item.book.id == book.id) return item;
    }
    return null;
  }

  /// Adds the book to a shelf. Returns false if it was already on a shelf.
  static Future<bool> add(Book book, String shelf) async {
    if (Connection.offline.value) await Connection.check();
    if (entryFor(book) != null) return false;
    final today = _today();
    final temporary = ShelfBook(
      id: _nextTemporaryId--,
      book: book,
      shelf: shelf,
      pagesRead: shelf == 'Read' ? book.pages : 0,
      rating: 0,
      notes: '',
      startedOn: shelf == 'Reading' || shelf == 'Read' ? today : null,
      finishedOn: shelf == 'Read' ? today : null,
    );
    _changes++;
    books.value = [temporary, ...?books.value];
    try {
      final added = await SaveQueue.add(() async {
        final row = await _service.addBook(book, shelf);
        // Known before the next change in the queue needs it.
        if (row != null) _realIds[temporary.id] = row.id;
        return row;
      });
      if (added == null) {
        // Already there, for example added on another device.
        _put(temporary.id, null);
        refresh().ignore();
        return false;
      }
      // Keep anything you changed meanwhile; only the id is new.
      final now = _find(temporary.id);
      if (now != null) _put(temporary.id, now.copyWith(id: added.id));
      _refreshLater();
      return true;
    } catch (_) {
      _put(temporary.id, null);
      rethrow;
    }
  }

  static Future<void> move(ShelfBook item, String shelf) => _change(
    item,
    ShelfService.moved(item, shelf),
    (real) => _service.moveBook(real, shelf),
  );

  static Future<void> rate(ShelfBook item, double rating) => _change(
    item,
    item.copyWith(rating: rating),
    (real) => _service.rateBook(real, rating),
  );

  static Future<void> updateProgress(ShelfBook item, int page) => _change(
    item,
    item.copyWith(pagesRead: ShelfService.clampPage(item, page)),
    (real) => _service.updateProgress(real, page),
  );

  static Future<void> remove(ShelfBook item) =>
      _change(item, null, _service.removeBook);

  /// Shows [after] (null = removed) right away, then saves.
  static Future<void> _change(
    ShelfBook item,
    ShelfBook? after,
    Future<void> Function(ShelfBook real) save,
  ) async {
    // Known to be offline: say so without changing anything.
    if (Connection.offline.value) await Connection.check();
    final index = books.value?.indexWhere((b) => b.id == item.id) ?? -1;
    _changes++;
    _put(item.id, after);
    try {
      await SaveQueue.add(
        () => save(item.copyWith(id: _realIds[item.id] ?? item.id)),
      );
      _refreshLater();
    } catch (_) {
      _changes++;
      final back = item.copyWith(id: _realIds[item.id] ?? item.id);
      if (after != null) {
        _put(item.id, back);
      } else {
        final list = [...?books.value];
        list.insert(index.clamp(0, list.length), back);
        books.value = list;
      }
      // The save may still have gone through, or a later change may have:
      // let Supabase have the last word.
      refresh().ignore();
      rethrow;
    }
  }

  /// After the last save: also brings the copy on this phone up to date.
  static void _refreshLater() {
    if (!SaveQueue.busy) refresh().ignore();
  }

  static ShelfBook? _find(int id) {
    for (final item in books.value ?? const <ShelfBook>[]) {
      if (item.id == id || item.id == _realIds[id]) return item;
    }
    return null;
  }

  /// Swaps the book with this id for [item], or takes it out if null.
  static void _put(int id, ShelfBook? item) {
    books.value = [
      for (final b in books.value ?? const <ShelfBook>[])
        if (b.id != id && b.id != _realIds[id]) b else ?item,
    ];
  }

  static String _today() => DateTime.now().toIso8601String().substring(0, 10);
}
