/// Local user profile (no account): display name, avatar/cover image
/// paths, joined date, plus the level/XP curve and reading-time
/// formatting used by the profile header and statistics screen.
library;

import 'dart:math' as math;

class UserProfile {
  UserProfile({
    this.displayName = '',
    this.avatarPath = '',
    this.coverPath = '',
    this.joinedAt = 0,
  });

  String displayName;
  String avatarPath;
  String coverPath;

  /// First-launch timestamp (ms since epoch); set once, persisted.
  int joinedAt;

  Map<String, dynamic> toJson() => {
    'displayName': displayName,
    'avatarPath': avatarPath,
    'coverPath': coverPath,
    'joinedAt': joinedAt,
  };

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
    displayName: j['displayName'] as String? ?? '',
    avatarPath: j['avatarPath'] as String? ?? '',
    coverPath: j['coverPath'] as String? ?? '',
    joinedAt: (j['joinedAt'] as num?)?.toInt() ?? 0,
  );
}

/// XP: 10 per chapter read + 1 per minute of reading.
int readingXp({required int chaptersRead, required int readingSeconds}) =>
    chaptersRead * 10 + readingSeconds ~/ 60;

/// Level curve: level n starts at 50*(n-1)^2 XP
/// (L1=0, L2=50, L3=200, L5=800, L10=4050, L20=18050, L29=39200).
int xpForLevel(int level) => level <= 1 ? 0 : 50 * (level - 1) * (level - 1);

int levelForXp(int xp) {
  if (xp <= 0) return 1;
  return (math.sqrt(xp / 50)).floor() + 1;
}

/// Progress (0..1) from the current level toward the next.
double levelProgress(int xp) {
  final level = levelForXp(xp);
  final start = xpForLevel(level);
  final end = xpForLevel(level + 1);
  if (end <= start) return 0;
  return ((xp - start) / (end - start)).clamp(0.0, 1.0);
}

/// Rank badge letter by level tier.
String rankForLevel(int level) => switch (level) {
  >= 40 => 'S',
  >= 30 => 'A',
  >= 20 => 'B',
  >= 12 => 'C',
  >= 6 => 'D',
  _ => 'E',
};

/// Compact reading time: «أقل من دقيقة», `45m`, `259h 6m`.
String formatReadingTime(int seconds, {required bool ar}) {
  if (seconds < 60) return ar ? 'أقل من دقيقة' : 'Less than a minute';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return ar ? '$minutes دقيقة' : '${minutes}m';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (ar) return rest == 0 ? '$hours ساعة' : '$hours ساعة و$rest دقيقة';
  return rest == 0 ? '${hours}h' : '${hours}h ${rest}m';
}

/// «انضم اليوم / قبل 3 أيام / قبل شهرين / قبل سنة واحدة» + English twin.
String joinedRelative(int joinedAtMs, {required bool ar, DateTime? now}) {
  if (joinedAtMs <= 0) return ar ? 'انضم اليوم' : 'Joined today';
  final joined = DateTime.fromMillisecondsSinceEpoch(joinedAtMs);
  final today = now ?? DateTime.now();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(joined.year, joined.month, joined.day)).inDays;
  if (days <= 0) return ar ? 'انضم اليوم' : 'Joined today';
  if (days == 1) return ar ? 'انضم أمس' : 'Joined yesterday';
  if (days < 30) {
    return ar ? 'انضم قبل $days يومًا' : 'Joined $days days ago';
  }
  final months = days ~/ 30;
  if (months < 12) {
    if (ar) {
      return months == 1
          ? 'انضم قبل شهر واحد'
          : months == 2
          ? 'انضم قبل شهرين'
          : 'انضم قبل $months أشهر';
    }
    return months == 1 ? 'Joined a month ago' : 'Joined $months months ago';
  }
  final years = days ~/ 365;
  if (ar) {
    return years == 1
        ? 'انضم قبل سنة واحدة'
        : years == 2
        ? 'انضم قبل سنتين'
        : 'انضم قبل $years سنوات';
  }
  return years == 1 ? 'Joined a year ago' : 'Joined $years years ago';
}
