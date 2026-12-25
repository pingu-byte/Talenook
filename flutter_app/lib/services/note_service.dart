import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/book_note.dart';
import 'connection.dart';
import 'local_copy.dart';

/// Your notes for a book on your shelves (book_notes table).
class NoteService {
  final _db = Supabase.instance.client;

  /// In page order. Notes with no page come last.
  Future<List<BookNote>> notesFor(int userBookId) async {
    final rows = await _db
        .from('book_notes')
        .select('id, user_book_id, body, page, created_at')
        .eq('user_book_id', userBookId)
        .order('page', ascending: true, nullsFirst: false)
        .order('created_at', ascending: true);
    // Swap this book's notes in the copy on this phone. The screen doesn't
    // wait for this.
    unawaited(
      LocalCopy.update(
        'notes',
        (saved) => [
          for (final row in saved)
            if (row['user_book_id'] != userBookId) row,
          ...rows,
        ],
      ),
    );
    return [for (final row in rows) BookNote.fromRow(row)];
  }

  /// This book's notes as last saved on this phone, in the same order.
  Future<List<BookNote>?> savedNotesFor(int userBookId) async {
    final rows = await LocalCopy.read('notes');
    if (rows == null) return null;
    return [
      for (final row in rows)
        if (row['user_book_id'] == userBookId) BookNote.fromRow(row),
    ];
  }

  /// Saves the notes of all your books on this phone, so they can be read
  /// offline even for books you haven't opened here.
  Future<void> saveAllOnPhone() async {
    const pageSize = 1000; // Supabase sends at most 1000 rows at a time
    final all = <Map<String, dynamic>>[];
    while (true) {
      final rows = await _db
          .from('book_notes')
          .select('id, user_book_id, body, page, created_at')
          .order('page', ascending: true, nullsFirst: false)
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(all.length, all.length + pageSize - 1);
      all.addAll(rows);
      if (rows.length < pageSize) break;
    }
    await LocalCopy.save('notes', all);
  }

  /// How many notes you wrote per book (user_books id -> count), for the
  /// For you tab. Never fails: without an answer from Supabase it counts the
  /// copy on this phone.
  Future<Map<int, int>> noteCounts() async {
    final rows = await _noteBookIds()
        .timeout(const Duration(seconds: 10))
        .catchError(
          (_) async =>
              await LocalCopy.read('notes') ?? <Map<String, dynamic>>[],
        );
    final counts = <int, int>{};
    for (final row in rows) {
      final id = (row['user_book_id'] as num?)?.toInt();
      if (id != null) counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  /// One small row per note: only which book it belongs to, not the text.
  Future<List<Map<String, dynamic>>> _noteBookIds() async {
    const pageSize = 1000; // Supabase sends at most 1000 rows at a time
    final all = <Map<String, dynamic>>[];
    while (true) {
      final rows = await _db
          .from('book_notes')
          .select('user_book_id')
          .order('id', ascending: true)
          .range(all.length, all.length + pageSize - 1);
      all.addAll(rows);
      if (rows.length < pageSize) return all;
    }
  }

  /// Saves a new note and returns it with its id.
  Future<BookNote> add(
    int userBookId,
    String body, {
    int? page,
    DateTime? createdAt,
  }) async {
    await Connection.check();
    final row = await _db
        .from('book_notes')
        .insert({
          'user_book_id': userBookId,
          'body': body.trim(),
          'page': page,
          if (createdAt != null)
            'created_at': createdAt.toUtc().toIso8601String(),
        })
        .select('id, body, page, created_at')
        .single();
    return BookNote.fromRow(row);
  }

  Future<void> update(int noteId, String body, {int? page}) async {
    await Connection.check();
    await _db
        .from('book_notes')
        .update({
          'body': body.trim(),
          'page': page,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', noteId);
  }

  Future<void> delete(int noteId) async {
    await Connection.check();
    await _db.from('book_notes').delete().eq('id', noteId);
  }
}
