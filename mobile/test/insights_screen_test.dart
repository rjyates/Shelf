import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/insights_screen.dart';

void main() {
  test('insightsRangeBounds covers inclusive windows', () {
    final now = DateTime.utc(2026, 12, 14);
    expect(insightsRangeBounds(InsightsRangePreset.d7, now: now), (
      from: '2026-12-08',
      to: '2026-12-14',
    ));
    expect(insightsRangeBounds(InsightsRangePreset.d30, now: now), (
      from: '2026-11-15',
      to: '2026-12-14',
    ));
    expect(insightsRangeBounds(InsightsRangePreset.w26, now: now), (
      from: '2026-06-16',
      to: '2026-12-14',
    ));
    expect(insightsRangeBounds(InsightsRangePreset.all, now: now), (
      from: '1970-01-01',
      to: '2026-12-14',
    ));
  });

  test('formatReadingDuration and heatmapLevel', () {
    expect(formatReadingDuration(45), '45s');
    expect(formatReadingDuration(90), '1m');
    expect(formatReadingDuration(3600), '1h');
    expect(formatReadingDuration(3660), '1h 1m');

    expect(heatmapLevel(0, 100), 0);
    expect(heatmapLevel(10, 100), 1);
    expect(heatmapLevel(30, 100), 2);
    expect(heatmapLevel(50, 100), 3);
    expect(heatmapLevel(90, 100), 4);
  });

  test('insightsRangeLabel covers presets', () {
    expect(insightsRangeLabel(InsightsRangePreset.d7), '7 days');
    expect(insightsRangeLabel(InsightsRangePreset.all), 'All time');
  });
}
