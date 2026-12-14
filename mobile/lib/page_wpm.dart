/// Page-dwell words-per-minute helpers (capture only).
///
/// A page contributes when dwell is between [minDwell] and [maxDwell] and it
/// has at least one word — skips flips and idle timeouts.
library;

int countWords(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  return trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
}

class PageWpmAccumulator {
  PageWpmAccumulator({
    this.minDwell = const Duration(seconds: 2),
    this.maxDwell = const Duration(minutes: 3),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration minDwell;
  final Duration maxDwell;
  final DateTime Function() _now;

  DateTime? _pageStartedAt;
  int? _pageWords;
  var wordsRead = 0;
  var dwellMs = 0;

  /// Begin (or replace) the current page sample.
  void beginPage(int wordsOnPage) {
    _flushCurrent();
    _pageStartedAt = _now();
    _pageWords = wordsOnPage < 0 ? 0 : wordsOnPage;
  }

  /// End the open page without starting another (session end).
  void endOpenPage() => _flushCurrent();

  int? get sessionWpm {
    if (wordsRead <= 0 || dwellMs <= 0) return null;
    return ((wordsRead * 60000) / dwellMs).round();
  }

  void reset() {
    _pageStartedAt = null;
    _pageWords = null;
    wordsRead = 0;
    dwellMs = 0;
  }

  void _flushCurrent() {
    final started = _pageStartedAt;
    final words = _pageWords;
    _pageStartedAt = null;
    _pageWords = null;
    if (started == null || words == null || words <= 0) return;
    final ms = _now().difference(started).inMilliseconds;
    if (ms < minDwell.inMilliseconds || ms > maxDwell.inMilliseconds) return;
    wordsRead += words;
    dwellMs += ms;
  }
}

/// Blend a session WPM into the stored overall typical (EMA).
int blendTypicalWpm(int? previous, int sessionWpm) {
  if (sessionWpm <= 0) return previous ?? 0;
  if (previous == null || previous <= 0) return sessionWpm;
  return (0.8 * previous + 0.2 * sessionWpm).round();
}
