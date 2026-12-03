import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models/board.dart';
import '../../state/app_state.dart';
import '../modes/score_view.dart';

/// 数据洞察：评分分布、和大众口味的分歧、最高分与来源构成。
class StatsPage extends StatelessWidget {
  const StatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final stats = _Stats.from(app);
    final scheme = context.colorScheme;
    return PrismScaffold(
      bar: PreferredSize(
        preferredSize: const Size.fromHeight(pageToolbarHeight),
        child: AppBar(
          leading: IconButton(
            icon: const GlyphIcon(Glyphs.chevronBack),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Text('数据洞察'),
        ),
      ),
      body: stats.total == 0
          ? NullStatus(
              label: '还没有可统计的数据',
              description: '先导入一些番，给它们打分或分档。',
              illustration: Illustration.search,
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                context.contentTopPadding + 8,
                16,
                context.bottomInset + 24,
              ),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _Stat(
                                label: '张谱',
                                value: '${app.boards.length}',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _Stat(label: '部番', value: '${stats.total}'),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _Stat(
                                label: '平均分',
                                value: stats.average == null
                                    ? '—'
                                    : stats.average!.toStringAsFixed(1),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _Stat(
                                label: '已评分',
                                value: '${stats.rated}',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _Section(
                          title: '评分分布',
                          child: Column(
                            children: [
                              for (var rate = 10; rate >= 1; rate--)
                                _Bar(
                                  label: '$rate',
                                  count: stats.distribution[rate] ?? 0,
                                  max: stats.maxBucket,
                                  color: Color(scoreColor(rate)),
                                ),
                              _Bar(
                                label: '未评',
                                count: stats.unrated,
                                max: stats.maxBucket,
                                color: const Color(0xFF868E96),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        _Section(
                          title: '和大众口味的分歧',
                          child: stats.disagreements.isEmpty
                              ? _Hint('导入带 Bangumi 评分的条目，并给自己打个分，就能看到差异。')
                              : Column(
                                  children: [
                                    for (final entry in stats.disagreements)
                                      _DiffRow(item: entry.$1, diff: entry.$2),
                                  ],
                                ),
                        ),
                        const SizedBox(height: 14),
                        _Section(
                          title: '我的最高分',
                          child: stats.top.isEmpty
                              ? _Hint('还没有评过分。')
                              : Column(
                                  children: [
                                    for (final item in stats.top)
                                      _TopRow(item: item),
                                  ],
                                ),
                        ),
                        const SizedBox(height: 14),
                        _Section(
                          title: '来源构成',
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final entry in stats.sources.entries)
                                Chip(
                                  label:
                                      '${_sourceLabel(entry.key)} ${entry.value}',
                                  selected: false,
                                  onPressed: null,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '统计按显示标题去重，同一部番出现在多张谱里只算一次。',
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  static String _sourceLabel(String source) => switch (source) {
    'bangumi' => 'Bangumi',
    'bilibili' => 'B 站',
    _ => '手动',
  };
}

class _Stats {
  _Stats({
    required this.total,
    required this.rated,
    required this.unrated,
    required this.average,
    required this.distribution,
    required this.sources,
    required this.disagreements,
    required this.top,
  });

  final int total;
  final int rated;
  final int unrated;
  final double? average;
  final Map<int, int> distribution;
  final Map<String, int> sources;
  final List<(BoardItem, double)> disagreements;
  final List<BoardItem> top;

  int get maxBucket {
    var max = 0;
    for (final count in distribution.values) {
      if (count > max) max = count;
    }
    if (unrated > max) max = unrated;
    return max == 0 ? 1 : max;
  }

  static _Stats from(AppState app) {
    final byTitle = <String, BoardItem>{};
    final sources = <String, int>{};
    for (final board in app.boards) {
      for (final item in board.items) {
        final key = item.ref.dedupeKeys.first;
        final existing = byTitle[key];
        if (existing == null ||
            item.effectiveRate > existing.effectiveRate) {
          byTitle[key] = item;
        }
      }
    }
    final distribution = <int, int>{for (var i = 10; i >= 1; i--) i: 0};
    var unrated = 0;
    var sum = 0;
    var rated = 0;
    final ratedItems = <BoardItem>[];
    for (final item in byTitle.values) {
      final source = item.ref.source;
      sources[source] = (sources[source] ?? 0) + 1;
      final rate = item.effectiveRate;
      if (rate <= 0) {
        unrated++;
        continue;
      }
      rated++;
      sum += rate;
      distribution[rate] = (distribution[rate] ?? 0) + 1;
      ratedItems.add(item);
    }
    final disagreements = <(BoardItem, double)>[];
    for (final item in ratedItems) {
      final score = item.ref.bangumiScore;
      if (score == null) continue;
      disagreements.add((item, item.effectiveRate - score));
    }
    disagreements.sort((a, b) => b.$2.abs().compareTo(a.$2.abs()));
    final top = List<BoardItem>.of(ratedItems)
      ..sort((a, b) {
        final byRate = b.effectiveRate.compareTo(a.effectiveRate);
        if (byRate != 0) return byRate;
        return (b.ref.bangumiScore ?? 0).compareTo(a.ref.bangumiScore ?? 0);
      });
    return _Stats(
      total: byTitle.length,
      rated: rated,
      unrated: unrated,
      average: rated == 0 ? null : sum / rated,
      distribution: distribution,
      sources: sources,
      disagreements: disagreements.take(8).toList(),
      top: top.take(5).toList(),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Surface(
      color: SurfaceLevel.card.colorOf(scheme),
      shape: AppShape.lg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
        child: Column(
          children: [
            Text(
              value,
              style: AppTextStyle.title3.of(context, emphasized: true),
            ),
            Text(
              label,
              style: AppTextStyle.caption2
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Surface(
      color: SurfaceLevel.card.colorOf(scheme),
      shape: AppShape.lg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: AppTextStyle.subheadline.of(context, emphasized: true),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.label,
    required this.count,
    required this.max,
    required this.color,
  });

  final String label;
  final int count;
  final int max;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              label,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Container(
              height: 12,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
              child: FractionallySizedBox(
                widthFactor: max == 0 ? 0 : (count / max).clamp(0, 1),
                child: Container(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 32,
            child: Text(
              '$count',
              textAlign: TextAlign.right,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiffRow extends StatelessWidget {
  const _DiffRow({required this.item, required this.diff});

  final BoardItem item;
  final double diff;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final positive = diff >= 0;
    final color = positive ? const Color(0xFF34C759) : scheme.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.ref.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline.of(context),
                ),
                Text(
                  '我 ${item.effectiveRate} · Bangumi '
                  '${item.ref.bangumiScore!.toStringAsFixed(1)}',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Text(
            '${positive ? '+' : ''}${diff.toStringAsFixed(1)}',
            style: AppTextStyle.subheadline.of(
              context,
              emphasized: true,
            ).copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow({required this.item});

  final BoardItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.ref.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.subheadline.of(context),
            ),
          ),
          if (item.note != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                '有短评',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${item.effectiveRate}',
              style: AppTextStyle.caption1.of(
                context,
                emphasized: true,
              ).copyWith(color: scheme.primary),
            ),
          ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTextStyle.caption1
          .of(context)
          .copyWith(color: context.colorScheme.onSurfaceVariant),
    );
  }
}
