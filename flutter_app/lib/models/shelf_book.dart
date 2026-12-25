import 'book.dart';

/// A book on one of your shelves (a row of user_books plus its book).
class ShelfBook {
  const ShelfBook({
    required this.id,
    required this.book,
    required this.shelf,
    required this.pagesRead,
    required this.rating,
    required this.notes,
    this.startedOn,
    this.finishedOn,
  });

  /// Row id in user_books.
  final int id;
  final Book book;

  /// 'Want to read', 'To be read', 'Reading', 'Read' or 'Not for me'.
  final String shelf;
  final int pagesRead;
  final double rating;
  final String notes;
  final String? startedOn;
  final String? finishedOn;

  /// The same entry with some things changed.
  ShelfBook copyWith({int? id, int? pagesRead, double? rating}) => ShelfBook(
    id: id ?? this.id,
    book: book,
    shelf: shelf,
    pagesRead: pagesRead ?? this.pagesRead,
    rating: rating ?? this.rating,
    notes: notes,
    startedOn: startedOn,
    finishedOn: finishedOn,
  );

  factory ShelfBook.fromRow(Map<String, dynamic> row) {
    final b = row['books'] as Map<String, dynamic>;
    return ShelfBook(
      id: (row['id'] as num).toInt(),
      book: Book(
        id: b['olid'].toString(),
        title: b['title']?.toString() ?? 'Untitled',
        author: b['author']?.toString() ?? '',
        coverUrl: b['cover_url']?.toString() ?? '',
        pages: (b['pages'] as num?)?.toInt() ?? 0,
        year: (b['year'] as num?)?.toInt(),
        description: b['description']?.toString(),
      ),
      shelf: row['status'].toString(),
      pagesRead: (row['pages_read'] as num?)?.toInt() ?? 0,
      rating: (row['rating'] as num?)?.toDouble() ?? 0,
      notes: row['notes']?.toString() ?? '',
      startedOn: row['started_on']?.toString(),
      finishedOn: row['finished_on']?.toString(),
    );
  }
}
