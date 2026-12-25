// ignore_for_file: avoid_print

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:booknest/services/taste_model.dart';

/// Fake "embeddings": random 384-number vectors where the first number
/// secretly decides how much you like a book.
List<double> fakeVector(Random random, double liking) {
  final v = [for (var i = 0; i < 384; i++) random.nextDouble() * 0.2 - 0.1];
  v[0] = liking;
  final n = sqrt(v.fold(0.0, (s, x) => s + x * x));
  return [for (final x in v) x / n];
}

void main() {
  final random = Random(1);

  // 20 rated books: thrillers by "Ann Lee" you loved, sci-fi you didn't.
  final shelf = [
    for (var i = 0; i < 10; i++)
      TasteBook(
        id: 'loved$i',
        title: 'Loved thriller $i',
        author: 'Ann Lee',
        shelf: 'Read',
        rating: 4.5 + (i.isEven ? 0.5 : 0),
        genres: const ['Fiction', 'Thrillers'],
        vector: fakeVector(random, 1),
      ),
    for (var i = 0; i < 10; i++)
      TasteBook(
        id: 'meh$i',
        title: 'Meh sci-fi $i',
        author: 'Bo Park',
        shelf: 'Read',
        rating: 1.5 + (i.isEven ? 0.5 : 0),
        genres: const ['Fiction', 'Science Fiction'],
        vector: fakeVector(random, -1),
      ),
  ];

  test('learns a useful rating model from 20 ratings', () {
    final model = TasteModel.learn(shelf)!;
    expect(model.ratedCount, 20);
    expect(model.usefulModel, isNotNull);
    print(
      'Rating model: leave-one-out error '
      '${model.ratingModel!.looError.toStringAsFixed(2)}★ '
      '(guessing your average: '
      '${model.ratingModel!.baselineError.toStringAsFixed(2)}★)',
    );
  });

  test('ranks a loved author + genre above a disliked one', () {
    final model = TasteModel.learn(shelf)!;
    final ranked = model.rank([
      Candidate(
        id: 'new-scifi',
        author: 'Bo Park',
        genres: const ['Science Fiction'],
        vector: fakeVector(random, -1),
      ),
      Candidate(
        id: 'new-thriller',
        author: 'Ann Lee',
        genres: const ['Thrillers'],
        vector: fakeVector(random, 1),
      ),
    ]);
    for (final s in ranked) {
      print(
        '${s.candidate.id}: total ${s.total.toStringAsFixed(2)}, '
        'predicted ${s.predicted?.toStringAsFixed(1)}★, '
        'author ${s.authorScore.toStringAsFixed(1)}, '
        'genre ${s.genreScore.toStringAsFixed(1)}, '
        'because you liked "${s.because}"',
      );
    }
    expect(ranked.first.candidate.id, 'new-thriller');
    expect(ranked.first.predicted!, greaterThan(4));
    expect(ranked.first.authorScore, 1);
    expect(ranked.first.genreScore, 1);
    expect(ranked.last.authorScore, -1);
  });

  test('with only 2 ratings it still ranks by similarity', () {
    final model = TasteModel.learn(shelf.take(2).toList())!;
    expect(model.usefulModel, isNull);
    final ranked = model.rank([
      Candidate(
        id: 'far',
        author: 'X',
        genres: const [],
        vector: fakeVector(random, -1),
      ),
      Candidate(
        id: 'close',
        author: 'Y',
        genres: const [],
        vector: fakeVector(random, 1),
      ),
    ]);
    expect(ranked.first.candidate.id, 'close');
  });

  group('notes', () {
    double bonus(int notes, {double rating = 3, String shelf = 'Read'}) =>
        TasteModel.noteBonus(shelf: shelf, rating: rating, notes: notes);

    TasteBook book(
      String id, {
      required double rating,
      int notes = 0,
      String author = 'Cy Moon',
      String genre = 'Mystery',
    }) => TasteBook(
      id: id,
      title: id,
      author: author,
      shelf: 'Read',
      rating: rating,
      genres: [genre],
      vector: fakeVector(Random(id.hashCode), 0.3),
      noteCount: notes,
    );

    test('add a small bonus that levels off', () {
      expect(bonus(0), 0);
      expect(bonus(1), closeTo(0.19, 0.01));
      expect(bonus(3), closeTo(0.38, 0.01));
      expect(bonus(10), greaterThan(bonus(3)));
      expect(bonus(1000), lessThan(TasteModel.maxNoteBonus));
    });

    test('add nothing to books you disliked or have not started', () {
      expect(bonus(20, rating: 2.5), 0);
      expect(bonus(20, rating: 0, shelf: 'Not for me'), 0);
      expect(bonus(20, rating: 4, shelf: 'Not for me'), 0);
      expect(bonus(20, rating: 0, shelf: 'Want to read'), 0);
      expect(bonus(3, rating: 0, shelf: 'Reading'), greaterThan(0));
    });

    test('lift the author and genre of a 3★ book, but only a little', () {
      final without = TasteModel.learn([...shelf, book('a', rating: 3)])!;
      final with5 = TasteModel.learn([
        ...shelf,
        book('a', rating: 3, notes: 5),
      ])!;
      expect(without.genreScores['mystery'], isNull);
      expect(with5.genreScores['mystery'], closeTo(0.47, 0.01));
      expect(with5.authorScores['cy moon'], closeTo(0.47, 0.01));
      // Still below an author you really rated highly.
      expect(with5.authorScores['ann lee'], 1);
    });

    test('never lower a score', () {
      for (final other in [1.0, 3.5, 5.0]) {
        double score(int notes) => TasteModel.learn([
          ...shelf,
          book('other', rating: other),
          book('noted', rating: 3, notes: notes),
        ])!.authorScores['cy moon']!;
        expect(score(4), greaterThanOrEqualTo(score(0)));
        expect(score(40), lessThanOrEqualTo(1));
      }
    });

    test('do not change the predicted stars', () {
      final candidate = Candidate(
        id: 'c',
        author: 'Z',
        genres: const [],
        vector: fakeVector(Random(7), 0.5),
      );
      double? predicted(int notes) =>
          TasteModel.learn([...shelf, book('a', rating: 3, notes: notes)])!
              .rank([candidate])
              .single
              .predicted;
      expect(predicted(0), isNotNull);
      expect(predicted(30), predicted(0));
    });

    test('are enough to start from when every book is 3★', () {
      expect(TasteModel.learn([book('a', rating: 3)]), isNull);
      final model = TasteModel.learn([book('a', rating: 3, notes: 2)])!;
      expect(model.liked.single.id, 'a');
    });
  });
}
