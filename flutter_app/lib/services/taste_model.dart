import 'dart:math';

/// Your taste, learned from your shelf. Plain Dart (no Flutter), so it can
/// be tested on its own. Same ideas as the Streamlit app's taste_model.py,
/// plus explicit author and genre scores.
///
/// Four signals, all built from your ratings:
///  1. Rating model: Ridge regression on the 384 embedding numbers predicts
///     how many stars you'd give a book. Only used once you have 8+ rated
///     books AND it beats "always guess your average" (leave-one-out test).
///  2. Taste vector: the average of your books' embeddings, weighted by
///     rating - 3 (5★ pulls strongly, 1★ pushes away, 3★ is neutral).
///  3. Author score: how you rated other books by the same author.
///  4. Genre score: how you rated books in the same genres (thriller, sci-fi…).
///
/// Notes you wrote give a book a small extra push in 2, 3 and 4 (see
/// [TasteModel.noteBonus]). The rating model only ever learns from your real
/// stars, so predicted stars stay honest.

/// One book from your shelf, ready for the model.
class TasteBook {
  const TasteBook({
    required this.id,
    required this.title,
    required this.author,
    required this.shelf,
    required this.rating,
    required this.genres,
    required this.vector,
    this.noteCount = 0,
  });

  final String id;
  final String title;
  final String author;

  /// 'Want to read', 'Reading', 'Read' or 'Not for me'.
  final String shelf;

  /// 0 = not rated, otherwise 0.5 - 5.
  final double rating;
  final List<String> genres;
  final List<double> vector;

  /// How many notes you wrote for this book.
  final int noteCount;
}

/// A book that might be recommended.
class Candidate {
  const Candidate({
    required this.id,
    required this.author,
    required this.genres,
    required this.vector,
  });

  final String id;
  final String author;
  final List<String> genres;
  final List<double> vector;
}

/// How a candidate scored. [total] is what the For you tab ranks by.
class CandidateScore {
  const CandidateScore({
    required this.candidate,
    required this.total,
    required this.similarity,
    required this.predicted,
    required this.authorScore,
    required this.genreScore,
    required this.because,
  });

  final Candidate candidate;

  /// Roughly "stars you'd give it", plus author and genre bonuses.
  final double total;

  /// Closeness to your taste vector (-1 to 1).
  final double similarity;

  /// Predicted stars (0.5 - 5), or null when there's no useful model yet.
  final double? predicted;

  /// -1 (authors you disliked) to 1 (authors you loved); 0 = unknown author.
  final double authorScore;

  /// -1 to 1, from how you rated books in the same genres; 0 = no overlap.
  final double genreScore;

  /// Title of your liked book it's closest to ("Because you liked …").
  final String because;
}

class TasteModel {
  TasteModel._({
    required this.ratingModel,
    required this.taste,
    required this.liked,
    required this.authorScores,
    required this.genreScores,
    required this.ratedCount,
  });

  static const minRatings = 8; // fewer rated books -> similarity only
  static const dislikeRating = 1.0; // "Not for me" without stars = 1★
  static const unratedReadWeight = 0.5; // finished/reading but not rated
  static const authorWeight = 0.4; // stars added for a loved author
  static const genreWeight = 0.4; // stars added for a perfect genre match
  static const maxNoteBonus = 0.75; // the most that notes can add to a book
  static const halfBonusNotes = 3; // this many notes give half of that

  /// Extra weight for a book you wrote notes in: a sign you cared about it,
  /// even at 3★. The first notes count most and it never passes
  /// [maxNoteBonus]: 1 note +0.19, 3 notes +0.38, 10 notes +0.58.
  ///
  /// No bonus below 3★ or on "Not for me" (those notes may be complaints),
  /// or before you started reading.
  static double noteBonus({
    required String shelf,
    required double rating,
    required int notes,
  }) {
    if (notes <= 0) return 0;
    if (shelf != 'Read' && shelf != 'Reading') return 0;
    if (rating > 0 && rating < 3) return 0;
    return maxNoteBonus * notes / (notes + halfBonusNotes);
  }

  static double _noteBonusOf(TasteBook b) =>
      noteBonus(shelf: b.shelf, rating: b.rating, notes: b.noteCount);

  final RidgeModel? ratingModel;
  final List<double> taste;
  final List<TasteBook> liked;
  final Map<String, double> authorScores;
  final Map<String, double> genreScores;
  final int ratedCount;

  /// The rating model, only when it's better than guessing your average.
  RidgeModel? get usefulModel =>
      ratingModel != null && ratingModel!.useful ? ratingModel : null;

  /// Learns your taste. Returns null when there's nothing to go on yet
  /// (no book you liked or wrote notes in).
  static TasteModel? learn(List<TasteBook> shelf) {
    // Ratings used for training ("labelled" books).
    final rated = <(TasteBook, double)>[
      for (final b in shelf)
        if (b.rating > 0)
          (b, b.rating)
        else if (b.shelf == 'Not for me')
          (b, dislikeRating),
    ];
    final ratedIds = {for (final r in rated) r.$1.id};

    // Weights for the taste vector, author and genre scores.
    final weighted = <(TasteBook, double)>[
      for (final r in rated) (r.$1, r.$2 - 3),
      for (final b in shelf)
        if (!ratedIds.contains(b.id) &&
            (b.shelf == 'Read' || b.shelf == 'Reading'))
          (b, unratedReadWeight),
    ].where((p) => p.$2 != 0).toList();

    // Books with notes, and how much extra those notes count.
    final noted = <(TasteBook, double)>[
      for (final b in shelf)
        if (_noteBonusOf(b) > 0) (b, _noteBonusOf(b)),
    ];

    var liked = [
      for (final p in weighted)
        if (p.$2 > 0) p.$1,
    ];
    // Nothing above 3★ yet: go by the books you wrote notes in.
    if (liked.isEmpty) liked = [for (final p in noted) p.$1];
    if (liked.isEmpty) return null;

    // Taste vector
    final dim = liked.first.vector.length;
    final taste = List<double>.filled(dim, 0);
    for (final (book, w) in [...weighted, ...noted]) {
      for (var j = 0; j < dim; j++) {
        taste[j] += w * book.vector[j];
      }
    }
    _normalise(taste);

    // Author and genre scores: sum of weights / sum of |weights|, so -1..1.
    // Notes are added on top, at most [maxNoteBonus] per author or genre, so
    // writing a note can only raise a score and never lowers it.
    Map<String, double> scoreBy(Iterable<String> Function(TasteBook) keys) {
      final sum = <String, double>{};
      final abs = <String, double>{};
      for (final (book, w) in weighted) {
        for (final key in keys(book).toSet()) {
          sum[key] = (sum[key] ?? 0) + w;
          abs[key] = (abs[key] ?? 0) + w.abs();
        }
      }
      final notes = <String, double>{};
      for (final (book, bonus) in noted) {
        for (final key in keys(book).toSet()) {
          notes[key] = min(maxNoteBonus, (notes[key] ?? 0) + bonus);
        }
      }
      return {
        for (final k in {...sum.keys, ...notes.keys})
          k: min(
            1.0,
            (sum.containsKey(k) ? sum[k]! / abs[k]! : 0.0) + (notes[k] ?? 0),
          ),
      };
    }

    // Rating model
    RidgeModel? model;
    final ys = [for (final r in rated) r.$2];
    if (rated.length >= minRatings && ys.any((y) => y != ys.first)) {
      model = RidgeModel.fit([for (final r in rated) r.$1.vector], ys);
    }

    return TasteModel._(
      ratingModel: model,
      taste: taste,
      liked: liked,
      authorScores: scoreBy((b) => [authorKey(b.author)].where((a) => a != '')),
      genreScores: scoreBy((b) => b.genres.map(genreKey).where(_usableGenre)),
      ratedCount: rated.length,
    );
  }

  /// Scores every candidate, best first.
  List<CandidateScore> rank(List<Candidate> candidates) {
    if (candidates.isEmpty) return [];
    final sims = [for (final c in candidates) _dot(c.vector, taste)];

    // Without a model, turn similarity into a star-like number: books more
    // similar than the average candidate go above 3★, less similar below.
    final mean = sims.reduce((a, b) => a + b) / sims.length;
    final sd = sqrt(
      sims.map((s) => (s - mean) * (s - mean)).reduce((a, b) => a + b) /
          sims.length,
    );

    final model = usefulModel;
    final scores = <CandidateScore>[];
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      final predicted = model?.predict(c.vector);
      final simStars = 3 + (sd > 0 ? ((sims[i] - mean) / sd).clamp(-2, 2) : 0);
      final author = authorScores[authorKey(c.author)] ?? 0;
      final genre = _genreMatch(c.genres);
      scores.add(
        CandidateScore(
          candidate: c,
          total:
              (predicted ?? simStars) +
              0.01 * sims[i] +
              authorWeight * author +
              genreWeight * genre,
          similarity: sims[i],
          predicted: predicted,
          authorScore: author,
          genreScore: genre,
          because: _closestLiked(c.vector),
        ),
      );
    }
    scores.sort((a, b) => b.total.compareTo(a.total));
    return scores;
  }

  /// Average score of the candidate's genres you have an opinion on.
  double _genreMatch(List<String> genres) {
    final known = genres
        .map(genreKey)
        .toSet()
        .where(genreScores.containsKey)
        .map((g) => genreScores[g]!)
        .toList();
    if (known.isEmpty) return 0;
    return known.reduce((a, b) => a + b) / known.length;
  }

  String _closestLiked(List<double> v) {
    var best = liked.first;
    var bestSim = -2.0;
    for (final b in liked) {
      final s = _dot(v, b.vector);
      if (s > bestSim) {
        bestSim = s;
        best = b;
      }
    }
    return best.title;
  }

  /// "Bessel A. van der Kolk M.D." and "Kolk" style names -> one key.
  static String authorKey(String author) =>
      author.split(',').first.trim().toLowerCase();

  /// "Fiction / Thrillers / Suspense" pieces -> "thrillers", "suspense".
  static String genreKey(String genre) => genre.trim().toLowerCase();

  static bool _usableGenre(String g) {
    const skip = {
      'fiction',
      'general',
      'nonfiction',
      'accessible book',
      'protected daisy',
      'in library',
      'large type books',
      'open library staff picks',
    };
    return g.isNotEmpty &&
        !skip.contains(g) &&
        !g.contains(':') &&
        g.length <= 40;
  }
}

/// Ridge regression: stars ≈ average + weights · embedding, with a penalty
/// (alpha) that keeps the weights small. Good when you have few ratings and
/// many numbers per book. Alpha is chosen by leave-one-out, like RidgeCV.
class RidgeModel {
  RidgeModel._(this._xs, this._mean, this._center, this._coef, this.alpha);

  static final alphas = [
    for (var i = 0; i < 25; i++) pow(10, -3 + i * 0.25).toDouble(),
  ];

  final List<List<double>> _xs; // centred training vectors
  final double _mean;
  final List<double> _center;
  final List<double> _coef;
  final double alpha;

  /// Leave-one-out error in stars (lower is better).
  late final double looError;

  /// Same, for "always guess your average rating".
  late final double baselineError;

  bool get useful => looError < baselineError;

  double predict(List<double> x) {
    final xc = [for (var j = 0; j < x.length; j++) x[j] - _center[j]];
    var y = _mean;
    for (var i = 0; i < _xs.length; i++) {
      y += _coef[i] * _dot(xc, _xs[i]);
    }
    return y.clamp(0.5, 5.0).toDouble();
  }

  static RidgeModel fit(List<List<double>> xs, List<double> ys) {
    final model = _fitBest(xs, ys);
    final n = ys.length;

    // Honest error: leave each book out, re-pick alpha, predict it.
    var err = 0.0;
    for (var i = 0; i < n; i++) {
      final m = _fitBest(
        [
          for (var k = 0; k < n; k++)
            if (k != i) xs[k],
        ],
        [
          for (var k = 0; k < n; k++)
            if (k != i) ys[k],
        ],
      );
      err += (m.predict(xs[i]) - ys[i]).abs();
    }
    model.looError = err / n;

    final total = ys.reduce((a, b) => a + b);
    var base = 0.0;
    for (final y in ys) {
      base += (y - (total - y) / (n - 1)).abs();
    }
    model.baselineError = base / n;
    return model;
  }

  /// Fits with every alpha and keeps the one with the smallest
  /// leave-one-out squared error (computed with the usual shortcut).
  static RidgeModel _fitBest(List<List<double>> xs, List<double> ys) {
    final n = ys.length;
    final dim = xs.first.length;
    final center = List<double>.filled(dim, 0);
    for (final x in xs) {
      for (var j = 0; j < dim; j++) {
        center[j] += x[j] / n;
      }
    }
    final xc = [
      for (final x in xs) [for (var j = 0; j < dim; j++) x[j] - center[j]],
    ];
    final mean = ys.reduce((a, b) => a + b) / n;
    final yc = [for (final y in ys) y - mean];
    final k = [
      for (var i = 0; i < n; i++)
        [for (var j = 0; j < n; j++) _dot(xc[i], xc[j])],
    ];

    RidgeModel? best;
    var bestErr = double.infinity;
    for (final alpha in alphas) {
      // coef = (K + alpha I)^-1 yc ;  hat matrix H = K (K + alpha I)^-1
      final a = [
        for (var i = 0; i < n; i++)
          [for (var j = 0; j < n; j++) k[i][j] + (i == j ? alpha : 0)],
      ];
      final chol = _cholesky(a);
      if (chol == null) continue;
      final coef = _cholSolve(chol, yc);
      var err = 0.0;
      for (var i = 0; i < n; i++) {
        // i-th column of (K + alpha I)^-1 K gives H[i][i]
        final col = _cholSolve(chol, [for (var r = 0; r < n; r++) k[r][i]]);
        final h = 1 / n + col[i];
        var fitted = 0.0;
        for (var r = 0; r < n; r++) {
          fitted += k[i][r] * coef[r];
        }
        final loo = (yc[i] - fitted) / (1 - h);
        err += loo * loo;
      }
      if (err < bestErr) {
        bestErr = err;
        best = RidgeModel._(xc, mean, center, coef, alpha);
      }
    }
    return best!;
  }

  /// Lower-triangular L with L Lᵀ = a, or null if a isn't positive definite.
  static List<List<double>>? _cholesky(List<List<double>> a) {
    final n = a.length;
    final l = [for (var i = 0; i < n; i++) List<double>.filled(n, 0)];
    for (var i = 0; i < n; i++) {
      for (var j = 0; j <= i; j++) {
        var s = a[i][j];
        for (var k = 0; k < j; k++) {
          s -= l[i][k] * l[j][k];
        }
        if (i == j) {
          if (s <= 0) return null;
          l[i][i] = sqrt(s);
        } else {
          l[i][j] = s / l[j][j];
        }
      }
    }
    return l;
  }

  static List<double> _cholSolve(List<List<double>> l, List<double> b) {
    final n = b.length;
    final y = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      var s = b[i];
      for (var k = 0; k < i; k++) {
        s -= l[i][k] * y[k];
      }
      y[i] = s / l[i][i];
    }
    final x = List<double>.filled(n, 0);
    for (var i = n - 1; i >= 0; i--) {
      var s = y[i];
      for (var k = i + 1; k < n; k++) {
        s -= l[k][i] * x[k];
      }
      x[i] = s / l[i][i];
    }
    return x;
  }
}

double _dot(List<double> a, List<double> b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s;
}

void _normalise(List<double> v) {
  final n = sqrt(_dot(v, v));
  if (n == 0) return;
  for (var i = 0; i < v.length; i++) {
    v[i] /= n;
  }
}
