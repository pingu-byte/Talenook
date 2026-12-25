import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../models/book.dart';
import '../models/book_details.dart';
import '../models/shelf_book.dart';
import 'book_details_service.dart';
import 'embedding_service.dart';
import 'note_service.dart';
import 'shelf_service.dart';
import 'taste_model.dart';

/// One book on the For you tab.
class RecPick {
  const RecPick({
    required this.book,
    required this.predicted,
    required this.because,
  });

  final Book book;

  /// Stars the model thinks you'd give it, or null without a model yet.
  final double? predicted;

  /// Title of your liked book it's closest to.
  final String because;
}

/// One row on the For you tab.
class RecRow {
  const RecRow({required this.kind, required this.name, required this.picks});

  /// 'top', 'because', 'author', 'subject' or 'discover'
  /// (used to pick the row title).
  final String kind;

  /// The book title, author or genre this row is about ('' if none).
  final String name;
  final List<RecPick> picks;
}

/// Everything the For you tab shows.
class ForYouFeed {
  const ForYouFeed({required this.rows, required this.ratedCount, this.model});

  final List<RecRow> rows;

  /// Books you rated (plus "Not for me" ones), used to train the model.
  final int ratedCount;

  /// The rating model, when it's good enough to use.
  final RidgeModel? model;

  /// Fewer than [TasteModel.minRatings] ratings: show the "Rate more
  /// books" card instead of picks.
  bool get needsRatings => ratedCount < TasteModel.minRatings;
}

/// For you, version 2 (machine learning).
///
/// 1. Your shelf books -> embeddings (Edge Function, cached in Supabase).
///    The function also looks each book up on Hardcover for genres + moods.
/// 2. TasteModel learns from your ratings: predicted stars (Ridge),
///    taste vector, author score, genre score. Books you wrote notes in
///    count a little more.
/// 3. Candidates: books by authors and in genres you like (Google Books),
///    drawn at random from your favourites so every launch is different.
/// 4. Candidates are embedded and ranked by the model, with a little
///    random "shake" so the order is fresh each time.
/// See the "Recommendations (ML)" part of README.md.
class RecommendService {
  static const _googleKey = String.fromEnvironment('GOOGLE_BOOKS_API_KEY');
  static const _maxShelfBooks = 80; // most recent books used for learning
  static const _perQuery = 8; // candidates kept from each search
  static const _shake = 0.35; // how much randomness is added (in stars)
  static const _duplicateSimilarity = 0.8; // same author + this = same book

  final _shelves = ShelfService();
  final _details = BookDetailsService();
  final _embeddings = EmbeddingService();
  final _notes = NoteService();
  final _random = Random(); // new seed every launch

  /// How much a shelf book counts when picking authors and genres to search.
  /// [notes] = how many notes you wrote for it.
  static double weight(ShelfBook item, {int notes = 0}) {
    if (item.shelf == 'Not for me') {
      return item.rating > 0 ? item.rating - 3 : -2;
    }
    if (item.shelf != 'Read' && item.shelf != 'Reading') return 0;
    final bonus = TasteModel.noteBonus(
      shelf: item.shelf,
      rating: item.rating,
      notes: notes,
    );
    return (item.rating > 0 ? item.rating - 3 : 0.5) + bonus;
  }

  /// Books that count as rated: stars, or on "Not for me".
  static int ratedCount(List<ShelfBook> books) =>
      books.where((b) => b.rating > 0 || b.shelf == 'Not for me').length;

  Future<ForYouFeed> forYou() async {
    final mine = await _shelves.myBooks();

    // Not enough ratings yet: the tab shows "Rate more books" instead.
    final rated = ratedCount(mine);
    if (rated < TasteModel.minRatings) {
      return ForYouFeed(rows: const [], ratedCount: rated);
    }

    final useful = mine
        .where((b) => b.rating > 0 || weight(b) != 0)
        .take(_maxShelfBooks)
        .toList();

    // Skip anything already on your shelves (same id or same title+author).
    final seen = <String>{
      for (final b in mine) ...[b.book.id, _key(b.book)],
    };

    // ---- 1. Your books -> embeddings + genres ----
    final (shelfEmb, noteCounts) = await (
      _embedShelf(useful),
      _notes.noteCounts(),
    ).wait;
    final tasteBooks = [
      for (final b in useful)
        if (shelfEmb[b.book.id] != null)
          TasteBook(
            id: b.book.id,
            title: b.book.title,
            author: b.book.author,
            shelf: b.shelf,
            rating: b.rating,
            genres: shelfEmb[b.book.id]!.genres,
            vector: shelfEmb[b.book.id]!.vector,
            noteCount: noteCounts[b.id] ?? 0,
          ),
    ];

    // ---- 2. Learn your taste ----
    final model = TasteModel.learn(tasteBooks);
    debugPrint('ForYou: rated=$rated useful=${useful.length} '
        'embedded=${shelfEmb.length} model=${model != null}');
    if (model == null) return ForYouFeed(rows: const [], ratedCount: rated);

    // ---- 3. Pick authors and genres to search (random each launch) ----
    final authorScore = <String, double>{};
    final genreScore = <String, double>{};
    final genreName = <String, String>{};
    for (final b in useful) {
      final w = weight(b, notes: noteCounts[b.id] ?? 0);
      final author = b.book.author.split(',').first.trim();
      if (author.isNotEmpty) {
        authorScore[author] = (authorScore[author] ?? 0) + w;
      }
      for (final g in shelfEmb[b.book.id]?.genres ?? const <String>[]) {
        final key = TasteModel.genreKey(g);
        if (!_usableGenre(key)) continue;
        genreScore[key] = (genreScore[key] ?? 0) + w;
        genreName[key] = g.trim();
      }
    }
    final queries = [
      for (final a in _drawFrom(authorScore, pool: 6, count: 3))
        ('author', a, 'inauthor:"$a"', 0),
      for (final g in _drawFrom(genreScore, pool: 8, count: 3))
        (
          'subject',
          genreName[g]!,
          'subject:"${genreName[g]}"',
          _random.nextInt(3) * 20,
        ),
    ];
    final results = await Future.wait(
      queries.map(
        (q) => _google(q.$3, startIndex: q.$4).catchError((_) => <_Found>[]),
      ),
    );

    // ---- 4. Candidates -> embeddings -> ranked by the model ----
    final found = <String, _Found>{};
    final queryOf = <String, int>{};
    for (var i = 0; i < queries.length; i++) {
      var kept = 0;
      for (final f in results[i]..shuffle(_random)) {
        if (f.book.coverUrl.isEmpty) continue;
        if (!seen.add(f.book.id) || !seen.add(_key(f.book))) continue;
        found[f.book.id] = f;
        queryOf[f.book.id] = i;
        if (++kept == _perQuery) break;
      }
    }
    final candEmb = await _embeddings.embed({
      for (final f in found.values)
        f.book.id: BookToEmbed(
          text: EmbeddingService.bookText(
            title: f.book.title,
            author: f.book.author,
            genres: f.genres,
            description: f.book.description,
          ),
          genres: f.genres,
          title: f.book.title,
          author: f.book.author,
          isbn: f.isbn,
        ),
    });
    final candidates = [
      for (final f in found.values)
        if (candEmb[f.book.id] != null)
          Candidate(
            id: f.book.id,
            author: f.book.author,
            // Genres from the function: Hardcover's when it found the book,
            // so they use the same names as your shelf books' genres.
            genres: candEmb[f.book.id]!.genres,
            vector: candEmb[f.book.id]!.vector,
          ),
    ];
    final ranked = _dropOtherEditions(model.rank(candidates), tasteBooks);

    // A little random shake so the order is fresh every launch, while
    // books the model likes a lot still tend to come first.
    final fresh = {
      for (final s in ranked) s.candidate.id: s.total + _shake * _gaussian(),
    };
    ranked.sort(
      (a, b) => fresh[b.candidate.id]!.compareTo(fresh[a.candidate.id]!),
    );

    RecPick pick(CandidateScore s) => RecPick(
      book: found[s.candidate.id]!.book,
      predicted: s.predicted,
      because: s.because,
    );

    // ---- 5. Rows. Each book shows up in one row only. ----
    final used = <String>{};
    List<RecPick> take(Iterable<CandidateScore> scores) {
      final picks = <RecPick>[];
      for (final s in scores) {
        if (picks.length == 12) break;
        if (used.add(s.candidate.id)) picks.add(pick(s));
      }
      return picks;
    }

    // Top picks for you: the best scores overall.
    final top = take(ranked);

    final rows = <RecRow>[];
    void addRow(String kind, String name, Iterable<CandidateScore> scores) {
      final picks = take(scores.where((s) => !used.contains(s.candidate.id)));
      if (picks.length >= 3) {
        rows.add(RecRow(kind: kind, name: name, picks: picks));
      } else {
        used.removeAll(picks.map((p) => p.book.id)); // give them back
      }
    }

    // Because you liked …: picks closest to one of your favourites
    // (a random one each launch, among books you rated 4★ or more).
    final favourites = {
      for (final b in tasteBooks)
        if (b.rating >= 4) b.title,
    }.toList()..shuffle(_random);
    for (final title in favourites) {
      final close = ranked.where((s) => s.because == title).toList();
      if (close.where((s) => !used.contains(s.candidate.id)).length >= 4) {
        addRow('because', title, close);
        break;
      }
    }

    // More by {author} / More in {genre}: one row per search.
    for (var i = 0; i < queries.length; i++) {
      addRow(
        queries[i].$1,
        queries[i].$2,
        ranked.where((s) => queryOf[s.candidate.id] == i),
      );
    }

    // New authors for you: good picks by authors not on your shelves.
    final shelfAuthors = {
      for (final b in mine) TasteModel.authorKey(b.book.author),
    };
    addRow(
      'discover',
      '',
      ranked.where(
        (s) => !shelfAuthors.contains(TasteModel.authorKey(s.candidate.author)),
      ),
    );

    rows.shuffle(_random);
    if (top.isNotEmpty) {
      rows.insert(0, RecRow(kind: 'top', name: '', picks: top));
    }
    return ForYouFeed(rows: rows, ratedCount: rated, model: model.usefulModel);
  }

  /// Embeddings for your shelf books: from the cache when possible,
  /// otherwise look up genres + description and embed them (first time only).
  Future<Map<String, Embedded>> _embedShelf(List<ShelfBook> books) async {
    final result = await _embeddings
        .lookup([for (final b in books) b.book.id])
        .catchError((Object e) {
          debugPrint('embed-books lookup failed: $e');
          return <String, Embedded>{};
        });
    final missing = books.where((b) => !result.containsKey(b.book.id)).toList();
    if (missing.isEmpty) return result;

    final details = await Future.wait(
      missing.map(
        (b) => _details.load(b.book).catchError((_) => const BookDetails()),
      ),
    );
    final added = await _embeddings.embed({
      for (var i = 0; i < missing.length; i++)
        missing[i].book.id: BookToEmbed(
          text: EmbeddingService.bookText(
            title: missing[i].book.title,
            author: missing[i].book.author,
            genres: details[i].categories,
            description: details[i].description ?? missing[i].book.description,
          ),
          genres: details[i].categories,
          title: missing[i].book.title,
          author: missing[i].book.author,
          isbn: details[i].isbn,
        ),
    });
    return {...result, ...added};
  }

  /// Drops other editions/translations: same author and nearly the same
  /// text as a book on your shelf or a better-ranked pick.
  static List<CandidateScore> _dropOtherEditions(
    List<CandidateScore> ranked,
    List<TasteBook> shelf,
  ) {
    final byAuthor = <String, List<List<double>>>{};
    for (final b in shelf) {
      byAuthor
          .putIfAbsent(TasteModel.authorKey(b.author), () => [])
          .add(b.vector);
    }
    final kept = <CandidateScore>[];
    for (final s in ranked) {
      final same = byAuthor.putIfAbsent(
        TasteModel.authorKey(s.candidate.author),
        () => [],
      );
      if (same.any((v) => _dot(v, s.candidate.vector) >= _duplicateSimilarity)) {
        continue;
      }
      same.add(s.candidate.vector);
      kept.add(s);
    }
    return kept;
  }

  Future<List<_Found>> _google(String query, {int startIndex = 0}) async {
      final uri = Uri.https('www.googleapis.com', '/books/v1/volumes', {
      'q': query,
      'maxResults': '40',
      'startIndex': '$startIndex',
      'printType': 'books',
      if (_googleKey.isNotEmpty) 'key': _googleKey,
    });
    final response = await http.get(uri).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return [];
    final items = (jsonDecode(response.body)['items'] as List?) ?? [];
    final found = [
      for (final item in items)
        if (item is Map<String, dynamic>)
          _Found(
            Book.fromGoogleBooks(item),
            <String>{
              for (final c
                  in ((item['volumeInfo'] as Map?)?['categories'] as List?) ??
                      [])
                ...c.toString().split(' / '),
            }.toList(),
            _isbn(item),
          ),
    ];
    // A random page can come back nearly empty: fall back to the first page.
    if (found.length < 6 && startIndex > 0) return _google(query);
    return found;
  }

  /// ISBN-13 (or ISBN-10) of a Google Books result, if it has one.
  static String? _isbn(Map<String, dynamic> item) {
    final ids =
        ((item['volumeInfo'] as Map?)?['industryIdentifiers'] as List?) ?? [];
    for (final type in ['ISBN_13', 'ISBN_10']) {
      for (final id in ids) {
        if (id is Map && id['type'] == type) {
          return id['identifier']?.toString();
        }
      }
    }
    return null;
  }

  /// Picks [count] names at random from the [pool] best-scoring ones.
  /// A higher score means a better chance of being picked.
  List<String> _drawFrom(
    Map<String, double> scores, {
    required int pool,
    required int count,
  }) {
    final remaining =
        (scores.entries.where((e) => e.value > 0).toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .take(pool)
            .toList();
    final picked = <String>[];
    while (picked.length < count && remaining.isNotEmpty) {
      final total = remaining.fold<double>(0, (sum, e) => sum + e.value);
      var roll = _random.nextDouble() * total;
      var index = 0;
      while (index < remaining.length - 1 && roll >= remaining[index].value) {
        roll -= remaining[index].value;
        index++;
      }
      picked.add(remaining.removeAt(index).key);
    }
    return picked;
  }

  /// A random number around 0 (bell curve, mostly between -2 and 2).
  double _gaussian() {
    final u = 1 - _random.nextDouble();
    return sqrt(-2 * log(u)) * cos(2 * pi * _random.nextDouble());
  }

  static double _dot(List<double> a, List<double> b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }

  /// Same book in another edition: compare simplified title + first author.
  static String _key(Book book) {
    final title = book.title.toLowerCase().split(RegExp(r'[:(]')).first;
    final author = book.author.split(',').first.toLowerCase();
    return '${title.replaceAll(RegExp(r'[^a-z0-9가-힣]'), '')}|${author.trim()}';
  }

  /// Genres that say nothing about taste.
  static bool _usableGenre(String g) {
    const skip = {
      'fiction',
      'general',
      'nonfiction',
      'accessible book',
      'in library',
      'large type books',
    };
    return g.isNotEmpty &&
        !skip.contains(g) &&
        !g.contains(':') &&
        g.length <= 40;
  }
}

/// A search result plus its genres and ISBN.
class _Found {
  _Found(this.book, this.genres, [this.isbn]);

  final Book book;
  final List<String> genres;
  final String? isbn;
}
