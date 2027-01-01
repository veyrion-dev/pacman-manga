import '../core/models.dart';
import '../core/source.dart';

/// One ranked recommendation with explainable reasons (chips).
class Recommendation {
  const Recommendation({
    required this.manga,
    required this.score,
    required this.reasonsAr,
    required this.reasonsEn,
  });

  final MangaItem manga;
  final double score;
  final List<String> reasonsAr;
  final List<String> reasonsEn;
}

/// Local taste profile learned on-device only: genre/author weights
/// from library membership, read chapters, completed titles and
/// bookmarked chapters. Nothing leaves the device.
class TasteProfile {
  TasteProfile(this.genreWeights, this.authorWeights);

  final Map<String, double> genreWeights;
  final Map<String, double> authorWeights;

  bool get isEmpty => genreWeights.isEmpty && authorWeights.isEmpty;

  static TasteProfile learn({
    required Iterable<MangaItem> library,
    required Map<String, List<ChapterItem>> chaptersByManga,
  }) {
    final genres = <String, double>{};
    final authors = <String, double>{};
    void add(Map<String, double> m, String key, double w) {
      final k = key.trim().toLowerCase();
      if (k.isEmpty) return;
      m[k] = (m[k] ?? 0) + w;
    }

    for (final manga in library) {
      final chapters = chaptersByManga[manga.id] ?? const <ChapterItem>[];
      final read = chapters.where((c) => c.read).length;
      final bookmarked = chapters.where((c) => c.bookmark).length;
      final completed = chapters.isNotEmpty && read == chapters.length;
      // Library = interest, read chapters = proven taste,
      // completion/bookmarks = strong taste.
      var weight = 1.0 + read.clamp(0, 50) * 0.12 + bookmarked * 0.8;
      if (completed) weight += 3;
      if (manga.status == MangaStatus.completed && read > 0) weight += 1;
      for (final g in manga.genres) {
        add(genres, g, weight);
      }
      add(authors, manga.author, weight * 1.4);
      add(authors, manga.artist, weight);
    }
    return TasteProfile(genres, authors);
  }
}

/// Rank [candidates] for [seed]: shared genres/author with the seed
/// plus the local taste profile. Seed itself and library titles are
/// excluded; duplicates collapse by id keeping the best score.
List<Recommendation> rankRecommendations({
  required MangaItem seed,
  required Iterable<MangaItem> candidates,
  required TasteProfile taste,
  Set<String> excludeIds = const {},
  int limit = 18,
}) {
  final seedGenres = seed.genres.map((g) => g.trim().toLowerCase()).toSet();
  final best = <String, Recommendation>{};
  for (final c in candidates) {
    if (c.id == seed.id || excludeIds.contains(c.id)) continue;
    var score = 0.0;
    final reasonsAr = <String>[];
    final reasonsEn = <String>[];
    final shared = c.genres
        .where((g) => seedGenres.contains(g.trim().toLowerCase()))
        .toList();
    if (shared.isNotEmpty) {
      score += shared.length * 3;
      reasonsAr.add('نفس النوع: ${shared.take(2).join('، ')}');
      reasonsEn.add('Same genre: ${shared.take(2).join(', ')}');
    }
    if (c.author.isNotEmpty &&
        seed.author.isNotEmpty &&
        c.author.trim().toLowerCase() == seed.author.trim().toLowerCase()) {
      score += 6;
      reasonsAr.add('نفس المؤلف');
      reasonsEn.add('Same author');
    }
    var tasteScore = 0.0;
    final loved = <String>[];
    for (final g in c.genres) {
      final w = taste.genreWeights[g.trim().toLowerCase()] ?? 0;
      if (w > 0) {
        tasteScore += w;
        loved.add(g);
      }
    }
    final authorW = taste.authorWeights[c.author.trim().toLowerCase()] ?? 0;
    tasteScore += authorW;
    if (tasteScore > 0) {
      score += tasteScore.clamp(0, 12);
      if (loved.isNotEmpty) {
        reasonsAr.add('لأنك تحب ${loved.take(2).join('، ')}');
        reasonsEn.add('Because you like ${loved.take(2).join(', ')}');
      } else if (authorW > 0) {
        reasonsAr.add('من مؤلف تقرأ له');
        reasonsEn.add('By an author you read');
      }
    }
    if (c.coverUrl.isNotEmpty) score += 0.5;
    if (score <= 0) continue;
    final rec = Recommendation(
      manga: c,
      score: score,
      reasonsAr: reasonsAr,
      reasonsEn: reasonsEn,
    );
    final old = best[c.id];
    if (old == null || rec.score > old.score) best[c.id] = rec;
  }
  final list = best.values.toList()
    ..sort((a, b) {
      final c = b.score.compareTo(a.score);
      return c != 0 ? c : a.manga.title.compareTo(b.manga.title);
    });
  return list.take(limit).toList();
}

/// Fetch recommendation candidates from the SAME source as [seed]:
/// search by its top genres and author. Failures are swallowed per
/// query so one bad search never empties the section.
Future<List<MangaItem>> fetchSourceCandidates(
  MangaSource source,
  MangaItem seed,
) async {
  final queries = <String>[
    ...seed.genres.take(3),
    if (seed.author.isNotEmpty) seed.author,
  ];
  final out = <MangaItem>[];
  for (final q in queries) {
    try {
      final page = await source.search(q, 1);
      out.addAll(page.manga);
    } catch (_) {
      // Keep going with the other queries.
    }
  }
  if (out.isEmpty) {
    try {
      out.addAll((await source.popular(1)).manga);
    } catch (_) {}
  }
  return out;
}
