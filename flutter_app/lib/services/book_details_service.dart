import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/book.dart';
import '../models/book_details.dart';

/// Looks up the full details of one book for the book page.
/// Google Books books ("gb:" ids) come from Google; Open Library books
/// come from Open Library, with Google filling in a missing description.
class BookDetailsService {
  static const _googleKey = String.fromEnvironment('GOOGLE_BOOKS_API_KEY');

  /// Books opened since launch, so opening one again is instant.
  static final _loaded = <String, BookDetails>{};

  Future<BookDetails> load(Book book) async =>
      _loaded[book.id] ??= await _fetch(book);

  Future<BookDetails> _fetch(Book book) async {
    return book.id.startsWith('gb:')
        ? _fromGoogle(book.id.substring(3))
        : _fromOpenLibrary(book);
  }

  // ---------- Google Books ----------

  Future<BookDetails> _fromGoogle(String volumeId) async {
    final data = await _getJson(
      Uri.https('www.googleapis.com', '/books/v1/volumes/$volumeId', {
        if (_googleKey.isNotEmpty) 'key': _googleKey,
      }),
    );
    final info = (data['volumeInfo'] as Map?) ?? {};
    final images = (info['imageLinks'] as Map?) ?? {};
    final ids = (info['industryIdentifiers'] as List?) ?? [];
    String? isbn;
    for (final type in ['ISBN_13', 'ISBN_10']) {
      for (final id in ids) {
        if (isbn == null && id is Map && id['type'] == type) {
          isbn = id['identifier']?.toString();
        }
      }
    }
    final cover = images['medium'] ?? images['small'] ?? images['thumbnail'];
    return BookDetails(
      subtitle: info['subtitle']?.toString(),
      authors: _strings(info['authors']),
      publisher: info['publisher']?.toString(),
      publishedDate: info['publishedDate']?.toString(),
      pages: (info['pageCount'] as num?)?.toInt(),
      // Google categories look like "Fiction / Literary"; keep them readable.
      categories: _strings(info['categories'])
          .expand((c) => c.split(' / '))
          .toSet()
          .toList(),
      language: info['language']?.toString(),
      isbn: isbn,
      description: _cleanHtml(info['description']?.toString()),
      averageRating: (info['averageRating'] as num?)?.toDouble(),
      ratingsCount: (info['ratingsCount'] as num?)?.toInt() ?? 0,
      ratingSource: 'Google Books',
      coverUrl: cover?.toString().replaceFirst('http://', 'https://'),
      link: info['infoLink']?.toString(),
    );
  }

  /// Description from Google for a book we only know by title and author.
  Future<String?> _googleDescription(Book book) async {
    var q = 'intitle:"${book.title}"';
    final author = book.author.split(',').first.trim();
    if (author.isNotEmpty) q += ' inauthor:"$author"';
    final data = await _getJson(
      Uri.https('www.googleapis.com', '/books/v1/volumes', {
        'q': q,
        'maxResults': '5',
        if (_googleKey.isNotEmpty) 'key': _googleKey,
      }),
    );
    for (final item in (data['items'] as List?) ?? []) {
      final info = item is Map ? item['volumeInfo'] : null;
      final text = info is Map ? info['description']?.toString() : null;
      if (text != null && text.isNotEmpty) return _cleanHtml(text);
    }
    return null;
  }

  // ---------- Open Library ----------

  Future<BookDetails> _fromOpenLibrary(Book book) async {
    final work = await _getJson(
      Uri.parse('https://openlibrary.org${book.id}.json'),
    );

    var description = work['description'];
    if (description is Map) description = description['value'];
    String? text = _cleanOpenLibrary(description?.toString());
    if (text == null || text.isEmpty) {
      text = await _googleDescription(book).catchError((_) => null);
    }

    double? average;
    var count = 0;
    try {
      final ratings = await _getJson(
        Uri.parse('https://openlibrary.org${book.id}/ratings.json'),
      );
      final summary = (ratings['summary'] as Map?) ?? {};
      average = (summary['average'] as num?)?.toDouble();
      count = (summary['count'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // No ratings available; the page just leaves them out.
    }

    return BookDetails(
      subtitle: work['subtitle']?.toString(),
      authors: book.author.isEmpty ? [] : book.author.split(', '),
      publishedDate:
          work['first_publish_date']?.toString() ??
          (book.year == null ? null : '${book.year}'),
      pages: book.pages > 0 ? book.pages : null,
      categories: _strings(work['subjects']).take(8).toList(),
      description: text,
      averageRating: average,
      ratingsCount: count,
      ratingSource: 'Open Library',
      link: 'https://openlibrary.org${book.id}',
    );
  }

  // ---------- Helpers ----------

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final response = await http.get(uri).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw Exception('Could not load book details (${response.statusCode})');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static List<String> _strings(Object? value) =>
      value is List ? value.map((v) => v.toString()).toList() : [];

  /// Google descriptions can contain HTML like <p>, <br> and &amp;.
  static String? _cleanHtml(String? text) {
    if (text == null) return null;
    var out = text.replaceAll(
      RegExp(r'<\s*(br|/p)\s*/?>', caseSensitive: false),
      '\n\n',
    );
    out = out.replaceAll(RegExp(r'<[^>]+>'), '');
    const entities = {
      '&amp;': '&',
      '&quot;': '"',
      '&#39;': "'",
      '&lt;': '<',
      '&gt;': '>',
      '&nbsp;': ' ',
    };
    entities.forEach((code, char) => out = out.replaceAll(code, char));
    return out.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  /// Drops the source notes and link lists Open Library often appends.
  static String? _cleanOpenLibrary(String? text) {
    if (text == null) return null;
    var out = text.split(RegExp(r'\n-{3,}')).first;
    out = out.replaceAll(
      RegExp(r'^\s*\[\d+\]:\s*\S+\s*$', multiLine: true),
      '',
    );
    out = out.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\[\d+\]'),
      (m) => m.group(1)!,
    );
    return out.trim();
  }
}
