import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/page_wpm.dart';

void main() {
  test('countWords splits on whitespace', () {
    expect(countWords('  one two  three '), 3);
    expect(countWords(''), 0);
  });

  test('accumulator ignores flips under min dwell', () {
    final clock = _Clock(DateTime.utc(2026, 1, 1, 12));
    final wpm = PageWpmAccumulator(now: clock.now);
    wpm.beginPage(100);
    clock.advance(const Duration(milliseconds: 500));
    wpm.beginPage(120);
    expect(wpm.wordsRead, 0);
  });

  test('accumulator records page words and session WPM', () {
    final clock = _Clock(DateTime.utc(2026, 1, 1, 12));
    final wpm = PageWpmAccumulator(now: clock.now);
    wpm.beginPage(100);
    clock.advance(const Duration(seconds: 60));
    wpm.beginPage(50);
    clock.advance(const Duration(seconds: 30));
    wpm.endOpenPage();
    expect(wpm.wordsRead, 150);
    expect(wpm.sessionWpm, 100); // 150 words / 1.5 min
  });

  test('blendTypicalWpm uses first sample then EMA', () {
    expect(blendTypicalWpm(null, 200), 200);
    expect(blendTypicalWpm(200, 100), 180);
  });
}

class _Clock {
  _Clock(this._now);
  DateTime _now;
  DateTime now() => _now;
  void advance(Duration d) => _now = _now.add(d);
}
