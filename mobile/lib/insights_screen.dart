import 'package:flutter/material.dart';

import 'achievement_watch.dart';
import 'api.dart';

const _ink = Color(0xff111111);
const _paper = Color(0xffffffff);
const _hairline = Color(0xff111111);

enum InsightsRangePreset { d7, d30, d90, w26, y1, all }

String insightsRangeLabel(InsightsRangePreset preset) => switch (preset) {
  InsightsRangePreset.d7 => '7 days',
  InsightsRangePreset.d30 => '30 days',
  InsightsRangePreset.d90 => '90 days',
  InsightsRangePreset.w26 => '26 weeks',
  InsightsRangePreset.y1 => '1 year',
  InsightsRangePreset.all => 'All time',
};

/// Inclusive [from]..[to] as YYYY-MM-DD for the Insights reading API.
({String from, String to}) insightsRangeBounds(
  InsightsRangePreset preset, {
  DateTime? now,
}) {
  final today = now ?? DateTime.now().toUtc();
  final to = _ymd(today);
  return switch (preset) {
    InsightsRangePreset.d7 => (
      from: _ymd(today.subtract(const Duration(days: 6))),
      to: to,
    ),
    InsightsRangePreset.d30 => (
      from: _ymd(today.subtract(const Duration(days: 29))),
      to: to,
    ),
    InsightsRangePreset.d90 => (
      from: _ymd(today.subtract(const Duration(days: 89))),
      to: to,
    ),
    InsightsRangePreset.w26 => (
      from: _ymd(today.subtract(Duration(days: 7 * 26 - 1))),
      to: to,
    ),
    InsightsRangePreset.y1 => (
      from: _ymd(today.subtract(const Duration(days: 364))),
      to: to,
    ),
    InsightsRangePreset.all => (from: '1970-01-01', to: to),
  };
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String formatReadingDuration(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '${minutes}m';
  final hours = minutes ~/ 60;
  final rem = minutes % 60;
  if (rem == 0) return '${hours}h';
  return '${hours}h ${rem}m';
}

/// 0–4 intensity buckets (e-ink friendly fill levels).
int heatmapLevel(int seconds, int maxSeconds) {
  if (seconds <= 0 || maxSeconds <= 0) return 0;
  final ratio = seconds / maxSeconds;
  if (ratio < 0.2) return 1;
  if (ratio < 0.4) return 2;
  if (ratio < 0.7) return 3;
  return 4;
}

/// Opens [InsightsScreen] for the signed-in [api].
Future<void> openInsightsScreen({
  required BuildContext context,
  required ShelfApi api,
  AchievementPresenter? achievements,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => InsightsScreen(api: api, achievements: achievements),
    ),
  );
}

/// Mobile Insights: pulse, activity heatmap, sources, sessions, achievements.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, required this.api, this.achievements});

  final ShelfApi api;
  final AchievementPresenter? achievements;

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  var _preset = InsightsRangePreset.w26;
  var _loading = true;
  String? _error;

  Map<String, dynamic>? _reading;
  Map<String, dynamic>? _widgets;
  Map<String, dynamic>? _achievements;
  Map<String, dynamic>? _library;
  Map<String, dynamic>? _prefs;
  Map<String, dynamic>? _stats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final bounds = insightsRangeBounds(_preset);
    try {
      final reading = await widget.api.insightsReading(
        from: bounds.from,
        to: bounds.to,
      );
      final widgets = await widget.api.insightsWidgets();
      final achievements = await widget.api.achievements();
      final library = await widget.api.insightsLibrary();
      final prefs = await widget.api.readingPrefs();
      final stats = await widget.api.catalogueStats();
      if (!mounted) return;
      setState(() {
        _reading = reading;
        _widgets = widgets;
        _achievements = achievements;
        _library = library;
        _prefs = prefs;
        _stats = stats;
        _loading = false;
      });
      // Same GET awarded keys on the server; toast any the shell has not seen.
      await widget.achievements?.check(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _setPreset(InsightsRangePreset preset) async {
    if (preset == _preset) return;
    setState(() => _preset = preset);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Insights'),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1.5, color: _hairline),
        ),
      ),
      body: RefreshIndicator(
        color: _ink,
        backgroundColor: _paper,
        onRefresh: _load,
        child: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _reading == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 80),
          Center(child: CircularProgressIndicator(color: _ink, strokeWidth: 2)),
        ],
      );
    }
    if (_error != null && _reading == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
        children: [
          Text(_error!, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _load, child: const Text('Retry')),
        ],
      );
    }

    final reading = _reading ?? const <String, dynamic>{};
    final streak =
        (reading['streak'] as Map?)?.cast<String, dynamic>() ??
        _widgetData('reading-streak');
    final heatmap = (reading['heatmap'] as List?) ?? const [];
    final sources =
        (reading['sourceDistribution'] as Map?)?.cast<String, dynamic>() ??
        const {};
    final timeline = (reading['sessionTimeline'] as List?) ?? const [];
    final typicalWpm = _prefs?['typicalWpm'];
    final goal = _widgetData('reading-goal');
    final dna = _widgetData('reading-dna');
    final challenge = _widgetData('monthly-challenge');

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
      children: [
        Text(
          'Sessions, shelf health, and habits.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in InsightsRangePreset.values)
              ChoiceChip(
                label: Text(insightsRangeLabel(preset)),
                selected: _preset == preset,
                selectedColor: _ink,
                labelStyle: TextStyle(
                  color: _preset == preset ? _paper : _ink,
                  fontWeight: FontWeight.w600,
                ),
                side: const BorderSide(color: _ink, width: 1.5),
                showCheckmark: false,
                onSelected: (_) => _setPreset(preset),
              ),
          ],
        ),
        if (_loading) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(minHeight: 2, color: _ink),
        ],
        const SizedBox(height: 28),
        _sectionTitle(context, 'Pulse'),
        const SizedBox(height: 12),
        _PulseGrid(
          streak: streak,
          goal: goal,
          challenge: challenge,
          typicalWpm: typicalWpm is num ? typicalWpm.round() : null,
          dna: dna,
        ),
        const SizedBox(height: 28),
        _sectionTitle(context, 'Reading activity'),
        Text(
          '${reading['from'] ?? ''} → ${reading['to'] ?? ''}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        _HeatmapStrip(days: heatmap),
        if (streak != null) ...[
          const SizedBox(height: 8),
          Text(
            'Streak ${streak['currentStreak'] ?? 0} · best ${streak['longestStreak'] ?? 0}',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ],
        const SizedBox(height: 28),
        _sectionTitle(context, 'Where you read'),
        const SizedBox(height: 12),
        _SourceBars(distribution: sources),
        const SizedBox(height: 28),
        _sectionTitle(context, 'Session spine'),
        const SizedBox(height: 8),
        if (timeline.isEmpty)
          Text(
            'Sessions appear here after you read or listen.',
            style: Theme.of(context).textTheme.bodyMedium,
          )
        else
          for (final raw in timeline.take(12))
            if (raw is Map) _SessionRow(session: raw.cast<String, dynamic>()),
        const SizedBox(height: 28),
        _sectionTitle(context, 'Shelf figures'),
        const SizedBox(height: 12),
        _ShelfFigures(stats: _stats),
        const SizedBox(height: 28),
        _sectionTitle(context, 'Achievements'),
        Text(
          _achievementsSummary(_achievements),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        ..._achievementTiles(_achievements),
        const SizedBox(height: 28),
        _sectionTitle(context, 'Library health'),
        const SizedBox(height: 12),
        _LibraryHealth(library: _library),
      ],
    );
  }

  Map<String, dynamic>? _widgetData(String type) {
    final list = _widgets?['widgets'];
    if (list is! List) return null;
    for (final item in list) {
      if (item is Map && item['type'] == type) {
        final data = item['data'];
        if (data is Map) return data.cast<String, dynamic>();
      }
    }
    return null;
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Text(title, style: Theme.of(context).textTheme.headlineSmall);
  }

  String _achievementsSummary(Map<String, dynamic>? payload) {
    if (payload == null) return '';
    final earned = payload['totalEarned'] ?? 0;
    final available = payload['totalAvailable'] ?? 0;
    return '$earned of $available unlocked';
  }

  List<Widget> _achievementTiles(Map<String, dynamic>? payload) {
    final cats = payload?['categories'];
    if (cats is! List) {
      return [
        Text(
          'Achievements unlock as you read, finish, and grow the shelf.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ];
    }
    final tiles = <Widget>[];
    for (final cat in cats) {
      if (cat is! Map) continue;
      final achievements = cat['achievements'];
      if (achievements is! List) continue;
      for (final raw in achievements) {
        if (raw is! Map) continue;
        final earned = raw['earned'] == true;
        if (!earned) continue;
        tiles.add(
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.emoji_events_outlined, color: _ink),
            title: Text(raw['name']?.toString() ?? 'Achievement'),
            subtitle: Text(raw['description']?.toString() ?? ''),
          ),
        );
      }
    }
    if (tiles.isEmpty) {
      return [
        Text(
          'No achievements unlocked yet.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ];
    }
    return tiles;
  }
}

class _PulseGrid extends StatelessWidget {
  const _PulseGrid({
    required this.streak,
    required this.goal,
    required this.challenge,
    required this.typicalWpm,
    required this.dna,
  });

  final Map<String, dynamic>? streak;
  final Map<String, dynamic>? goal;
  final Map<String, dynamic>? challenge;
  final int? typicalWpm;
  final Map<String, dynamic>? dna;

  @override
  Widget build(BuildContext context) {
    final last7 = (streak?['lastSevenDays'] as List?) ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _PulseCard(
                label: 'Streak',
                value: '${streak?['currentStreak'] ?? 0}',
                meta: 'best ${streak?['longestStreak'] ?? 0}',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _PulseCard(
                label: 'Pace',
                value: typicalWpm == null ? '—' : '$typicalWpm',
                meta: typicalWpm == null ? 'words / min' : 'wpm typical',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _PulseCard(
                label: 'Year goal',
                value: _goalValue(goal),
                meta: goal?['year']?.toString() ?? '',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _PulseCard(
                label: 'This month',
                value:
                    '${challenge?['progress'] ?? 0}/${challenge?['target'] ?? 2}',
                meta: challenge?['title']?.toString() ?? 'Finish two books',
              ),
            ),
          ],
        ),
        if (dna != null) ...[
          const SizedBox(height: 12),
          _PulseCard(
            label: 'Reading DNA',
            value: dna!['archetype']?.toString() ?? 'Uncharted',
            meta: [dna!['lengthLabel'], dna!['timeLabel'], dna!['speedLabel']]
                .whereType<String>()
                .where((s) => s.isNotEmpty && s != '—')
                .join(' · '),
          ),
        ],
        if (last7.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Last seven days',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < last7.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: last7[i] == true ? _ink : _paper,
                        border: Border.all(color: _ink, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  String _goalValue(Map<String, dynamic>? goal) {
    if (goal == null) return '—';
    final done = goal['completedBooks'] ?? 0;
    final target = goal['goalBooks'];
    if (target == null) return '$done';
    return '$done / $target';
  }
}

class _PulseCard extends StatelessWidget {
  const _PulseCard({
    required this.label,
    required this.value,
    required this.meta,
  });

  final String label;
  final String value;
  final String meta;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: _ink, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.headlineSmall),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(meta, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeatmapStrip extends StatelessWidget {
  const _HeatmapStrip({required this.days});

  final List<dynamic> days;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) {
      return Text(
        'No reading sessions in this range yet.',
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    var maxSeconds = 0;
    final parsed = <({String day, int seconds})>[];
    for (final raw in days) {
      if (raw is! Map) continue;
      final day = raw['day']?.toString() ?? '';
      final seconds = (raw['readingSeconds'] as num?)?.toInt() ?? 0;
      if (day.isEmpty) continue;
      parsed.add((day: day, seconds: seconds));
      if (seconds > maxSeconds) maxSeconds = seconds;
    }
    // Show at most the last 84 days (~12 weeks) for density on phone.
    final slice = parsed.length > 84
        ? parsed.sublist(parsed.length - 84)
        : parsed;
    return Wrap(
      spacing: 3,
      runSpacing: 3,
      children: [
        for (final day in slice)
          Tooltip(
            message: '${day.day}: ${formatReadingDuration(day.seconds)}',
            child: SizedBox(
              width: 12,
              height: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _fillForLevel(heatmapLevel(day.seconds, maxSeconds)),
                  border: Border.all(color: _ink, width: 1),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Color _fillForLevel(int level) => switch (level) {
    0 => _paper,
    1 => const Color(0xffdddddd),
    2 => const Color(0xff999999),
    3 => const Color(0xff555555),
    _ => _ink,
  };
}

class _SourceBars extends StatelessWidget {
  const _SourceBars({required this.distribution});

  final Map<String, dynamic> distribution;

  @override
  Widget build(BuildContext context) {
    final slices = distribution['slices'];
    final total = (distribution['totalSeconds'] as num?)?.toInt() ?? 0;
    if (slices is! List || slices.isEmpty || total <= 0) {
      return Text(
        'No sessions in this range yet.',
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    final rows = <Widget>[];
    for (final raw in slices) {
      if (raw is! Map) continue;
      final bucket = raw['bucket']?.toString() ?? 'other';
      final seconds = (raw['readingSeconds'] as num?)?.toInt() ?? 0;
      final frac = (seconds / total).clamp(0.0, 1.0);
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      bucket,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Text(
                    formatReadingDuration(seconds),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 10,
                child: FractionallySizedBox(
                  widthFactor: frac,
                  alignment: Alignment.centerLeft,
                  child: const ColoredBox(color: _ink),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.session});

  final Map<String, dynamic> session;

  @override
  Widget build(BuildContext context) {
    final title = session['bookTitle']?.toString() ?? 'Untitled';
    final seconds = (session['durationSeconds'] as num?)?.toInt() ?? 0;
    final ended = session['endedAt']?.toString() ?? '';
    final source = session['bookSource']?.toString() ?? '';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(
        [
          if (ended.length >= 10) ended.substring(0, 10),
          if (source.isNotEmpty) source,
        ].join(' · '),
      ),
      trailing: Text(
        formatReadingDuration(seconds),
        style: Theme.of(context).textTheme.labelLarge,
      ),
    );
  }
}

class _ShelfFigures extends StatelessWidget {
  const _ShelfFigures({required this.stats});

  final Map<String, dynamic>? stats;

  @override
  Widget build(BuildContext context) {
    if (stats == null) {
      return Text('—', style: Theme.of(context).textTheme.bodyMedium);
    }
    final avg = (stats!['average_progress'] as num?)?.toDouble() ?? 0;
    final pct = progressPercent(avg);
    return Column(
      children: [
        _figure(context, 'Books on your shelf', '${stats!['books'] ?? 0}'),
        _figure(context, 'Books finished', '${stats!['finished'] ?? 0}'),
        _figure(context, 'Currently reading', '${stats!['reading'] ?? 0}'),
        _figure(context, 'Average progress', '$pct%'),
      ],
    );
  }

  Widget _figure(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodyLarge),
          ),
          Text(value, style: Theme.of(context).textTheme.labelLarge),
        ],
      ),
    );
  }
}

class _LibraryHealth extends StatelessWidget {
  const _LibraryHealth({required this.library});

  final Map<String, dynamic>? library;

  @override
  Widget build(BuildContext context) {
    if (library == null) {
      return Text('—', style: Theme.of(context).textTheme.bodyMedium);
    }
    final formats = (library!['formatDistribution'] as Map?)
        ?.cast<String, dynamic>();
    final slices = formats?['slices'];
    final total = formats?['total'] ?? 0;
    if (slices is! List || slices.isEmpty) {
      return Text(
        'Catalogue health appears after books are on the shelf.',
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Formats · $total titles',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        for (final raw in slices)
          if (raw is Map)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      raw['key']?.toString() ??
                          raw['format']?.toString() ??
                          'unknown',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                  Text(
                    '${raw['count'] ?? 0}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
