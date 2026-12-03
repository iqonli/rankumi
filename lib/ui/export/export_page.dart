import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/platform.dart';
import '../../data/models/board.dart';
import '../../state/app_state.dart';
import '../../state/board_controller.dart';
import '../breakpoints.dart';
import '../dialogs.dart';
import '../glyphs.dart';
import 'export_service.dart';

/// 导出页：样式选项 + 实时预览 + PNG/JSON 导入导出。
class ExportPage extends StatefulWidget {
  const ExportPage({super.key, required this.controller});

  final BoardController controller;

  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  Timer? _previewDebounce;
  Timer? _noticeTimer;
  Uint8List? _preview;
  int _pageCount = 0;
  int _generation = 0;
  bool _previewLoading = false;
  bool _previewInFlight = false;
  bool _previewPending = false;
  bool _exporting = false;
  String? _previewError;
  String? _notice;

  /// 一次可以导出多种模式；默认跟随当前模式。
  late final Set<BoardMode> _modes = {widget.controller.board.mode};

  /// 0 = 全部；否则只导出前 N 部。
  int _topN = 0;

  BoardStyle get _style => widget.controller.board.style;

  List<Board> _boardsToExport() {
    final source = widget.controller.board;
    final modes = BoardMode.values.where(_modes.contains).toList();
    if (modes.isEmpty) modes.add(source.mode);
    return [for (final mode in modes) _cloneForMode(source, mode)];
  }

  Board _cloneForMode(Board source, BoardMode mode) {
    final board = source.copy();
    board.mode = mode;
    if (_topN > 0 && board.items.length > _topN) {
      if (mode == BoardMode.score) {
        board.items.sort(
          (a, b) => b.effectiveRate.compareTo(a.effectiveRate),
        );
      } else if (mode == BoardMode.tier) {
        final order = {
          for (var i = 0; i < board.tiers.length; i++) board.tiers[i].id: i,
        };
        board.items.sort((a, b) =>
          (order[a.tierId] ?? board.tiers.length)
            .compareTo(order[b.tierId] ?? board.tiers.length));
      }
      board.items.removeRange(_topN, board.items.length);
    }
    return board;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _schedulePreview(immediate: true);
    });
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _noticeTimer?.cancel();
    _generation++;
    super.dispose();
  }

  void _flash(String message) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _updateStyle(void Function(BoardStyle style) mutate) {
    final style = widget.controller.board.style.copy();
    mutate(style);
    widget.controller.updateStyle(style, record: false);
    _schedulePreview();
  }

  void _schedulePreview({bool immediate = false}) {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(
      Duration(milliseconds: immediate ? 0 : 380),
      () => _generatePreview(),
    );
  }

  Future<void> _generatePreview() async {
    final generation = ++_generation;
    if (_previewInFlight) {
      _previewPending = true;
      return;
    }
    _previewInFlight = true;
    setState(() {
      _previewLoading = true;
      _previewError = null;
    });
    try {
      final boards = _boardsToExport();
      final result = await ExportService.renderPreview(boards.first);
      if (!mounted || generation != _generation) return;
      setState(() {
        _preview = result.$1;
        _pageCount = result.$2;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _previewError = error is ExportException
            ? error.message
            : '预览生成失败：$error';
      });
    } finally {
      _previewInFlight = false;
      if (mounted && _previewPending) {
        _previewPending = false;
        _schedulePreview(immediate: true);
      } else if (mounted && generation == _generation) {
        setState(() => _previewLoading = false);
      }
    }
  }

  Future<(List<Uint8List>, List<String>, int)> _renderSelection() async {
    final pngs = <Uint8List>[];
    final names = <String>[];
    var missingCovers = 0;
    for (final board in _boardsToExport()) {
      final pages = await ExportService.renderPngs(
        board,
        onMissingCovers: (count) => missingCovers += count,
      );
      for (var i = 0; i < pages.length; i++) {
        pngs.add(pages[i]);
        names.add(
          pages.length == 1
              ? '${board.title}-${board.mode.label}'
              : '${board.title}-${board.mode.label}-${i + 1}',
        );
      }
    }
    return (pngs, names, missingCovers);
  }

  Future<void> _savePng() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final (pngs, names, missing) = await _renderSelection();
      final path = await ExportService.savePngs(
        pngs,
        widget.controller.board.title,
        names: names,
      );
      if (!mounted) return;
      if (isDesktop) {
        if (path == null) return;
        _flash('已保存到 $path${missing > 0 ? '（$missing 张封面未加载）' : ''}');
      } else {
        _flash('已保存 ${pngs.length} 张图片到相册${missing > 0 ? '（$missing 张封面未加载）' : ''}');
      }
    } catch (error) {
      _flash(error is ExportException ? error.message : '导出失败：$error');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _sharePng() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final (pngs, names, missing) = await _renderSelection();
      await ExportService.sharePngs(
        pngs,
        widget.controller.board.title,
        names: names,
      );
      if (missing > 0) _flash('$missing 张封面未加载');
    } catch (error) {
      _flash(error is ExportException ? error.message : '分享失败：$error');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportJson() async {
    final app = context.read<AppState>();
    try {
      final json = app.encodeBoard(widget.controller.board);
      final path = await ExportService.saveJson(
        json,
        widget.controller.board.title,
      );
      if (!mounted) return;
      if (isDesktop) {
        if (path == null) return;
        _flash('已导出 JSON：$path');
      } else {
        _flash('已打开分享面板');
      }
    } catch (error) {
      _flash(error is ExportException ? error.message : '导出 JSON 失败：$error');
    }
  }

  Future<void> _importJson() async {
    try {
      final text = await ExportService.pickJsonText();
      if (text == null || !mounted) return;
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        throw const FormatException('不是番谱导出的 JSON（缺少 items 列表）');
      }
      final app = context.read<AppState>();
      final board = await app.addBoardFromJson(decoded);
      if (!mounted) return;
      await showMessage(
        context,
        title: '导入成功',
        message: '「${board.title}」已加入首页。',
      );
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (error) {
      _flash(error is ExportException ? error.message : '导入失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final board = widget.controller.board;
    final scheme = context.colorScheme;
    return PrismScaffold(
      bar: PreferredSize(
        preferredSize: const Size.fromHeight(pageToolbarHeight),
        child: AppBar(
          leading: IconButton(
            icon: const GlyphIcon(Glyphs.chevronBack),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Text('导出'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Text(
                  '${board.mode.label} · ${board.items.length} 部',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = isExpandedWidth(constraints.maxWidth);
          final options = _optionsPanel(context);
          final preview = _previewPanel(context);
          if (!wide) {
            return ListView(
              padding: EdgeInsets.fromLTRB(
                14,
                context.contentTopPadding + 8,
                14,
                context.bottomInset + 24,
              ),
              children: [
                SizedBox(
                  height: constraints.maxHeight < 700 ? 260 : 360,
                  child: preview,
                ),
                const SizedBox(height: 14),
                options,
              ],
            );
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              context.contentTopPadding + 8,
              16,
              context.bottomInset + 20,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 344,
                  child: SingleChildScrollView(child: options),
                ),
                const SizedBox(width: 14),
                Expanded(child: preview),
              ],
            ),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------ 选项

  Widget _optionsPanel(BuildContext context) {
    final style = _style;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panel(
          context,
          title: '画面',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedControl<int>(
                segments: const [
                  (720, '720'),
                  (1080, '1080'),
                  (1440, '1440'),
                  (2160, '2160'),
                ],
                value: style.width,
                onChanged: (value) => _updateStyle((s) => s.width = value),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const SizedBox(width: 64, child: Text('列数')),
                  Expanded(
                    child: Slider(
                      value: style.columns.toDouble(),
                      min: 2,
                      max: 8,
                      divisions: 6,
                      label: '${style.columns} 列',
                      onChanged: (value) =>
                          _updateStyle((s) => s.columns = value.round()),
                    ),
                  ),
                  SizedBox(
                    width: 20,
                    child: Text('${style.columns}', textAlign: TextAlign.right),
                  ),
                ],
              ),
              _switchRow(
                '深色背景',
                style.dark,
                (value) => _updateStyle((s) => s.dark = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _panel(
          context,
          title: '卡片',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _styleSlider(
                context,
                '间距',
                style.gapScale,
                min: 0.5,
                max: 2.0,
                display: '${style.gapScale.toStringAsFixed(1)}×',
                onChanged: (value) => _updateStyle((s) => s.gapScale = value),
              ),
              _styleSlider(
                context,
                '圆角',
                style.radius,
                min: 0,
                max: 28,
                display: '${style.radius.round()}',
                onChanged: (value) => _updateStyle((s) => s.radius = value),
              ),
              _styleSlider(
                context,
                '封面比例',
                style.coverRatio,
                min: 1.2,
                max: 1.6,
                display: style.coverRatio.toStringAsFixed(2),
                onChanged: (value) =>
                    _updateStyle((s) => s.coverRatio = value),
              ),
              _switchRow(
                '显示标题',
                style.showTitle,
                (value) => _updateStyle((s) => s.showTitle = value),
              ),
              _switchRow(
                '显示短评',
                style.showNote,
                (value) => _updateStyle((s) => s.showNote = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _panel(
          context,
          title: '内容',
          child: Column(
            children: [
              _switchRow(
                '个人评分角标',
                style.showScore,
                (value) => _updateStyle((s) => s.showScore = value),
              ),
              _switchRow(
                '来源评分',
                style.showSource,
                (value) => _updateStyle((s) => s.showSource = value),
              ),
              _switchRow(
                '显示名次',
                style.showRank,
                (value) => _updateStyle((s) => s.showRank = value),
              ),
              _switchRow(
                '水印',
                style.watermark,
                (value) => _updateStyle((s) => s.watermark = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _panel(
          context,
          title: '导出范围',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final mode in BoardMode.values)
                    Chip(
                      label: mode.label,
                      selected: _modes.contains(mode),
                      onPressed: () {
                        setState(() {
                          if (_modes.contains(mode) && _modes.length > 1) {
                            _modes.remove(mode);
                          } else {
                            _modes.add(mode);
                          }
                        });
                        _schedulePreview();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '可以一次导出多种模式；预览显示第一个选中的模式。',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              SegmentedControl<int>(
                segments: const [
                  (0, '全部'),
                  (50, '前 50'),
                  (100, '前 100'),
                  (200, '前 200'),
                ],
                value: _topN,
                onChanged: (value) {
                  setState(() => _topN = value);
                  _schedulePreview();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _panel(
          context,
          title: '导出',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _exporting ? null : _savePng,
                icon: const GlyphIcon(AppGlyphs.importArrow, size: 17),
                label: Text(_exporting ? '处理中…' : '保存 PNG 长图'),
              ),
              if (!isDesktop) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _exporting ? null : _sharePng,
                  icon: const GlyphIcon(AppGlyphs.exportArrow, size: 17),
                  label: const Text('分享图片'),
                ),
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _exporting ? null : _exportJson,
                icon: const GlyphIcon(AppGlyphs.exportArrow, size: 17),
                label: const Text('导出 JSON'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: _exporting ? null : _importJson,
                icon: const GlyphIcon(AppGlyphs.importArrow, size: 17),
                label: const Text('导入 JSON 到首页'),
              ),
              const SizedBox(height: 6),
              Text(
                'PNG 超过约 12000px 会自动切成多页；JSON 包含四种模式的全部数据。',
                style: AppTextStyle.caption2
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
              if (_notice != null) ...[
                const SizedBox(height: 10),
                Surface(
                  color: context.colorScheme.primary.withValues(alpha: 0.10),
                  shape: AppShape.sm,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      _notice!,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: context.colorScheme.primary),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _styleSlider(
    BuildContext context,
    String title,
    double value, {
    required double min,
    required double max,
    required String display,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 64, child: Text(title)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 42,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: context.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _switchRow(String title, bool value, ValueChanged<bool> onChanged) {
    return Row(
      children: [
        Expanded(child: Text(title)),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _panel(
    BuildContext context, {
    required String title,
    required Widget child,
  }) {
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

  // ------------------------------------------------------------ 预览

  Widget _previewPanel(BuildContext context) {
    final scheme = context.colorScheme;
    return Surface(
      color: SurfaceLevel.card.colorOf(scheme),
      shape: AppShape.lg,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Row(
              children: [
                Text(
                  '预览',
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                const SizedBox(width: 8),
                Text(
                  _modes.map((mode) => mode.label).join(' / '),
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                if (_pageCount > 1) ...[
                  const SizedBox(width: 8),
                  Text(
                    '共 $_pageCount 页',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
                const Spacer(),
                IconButton(
                  tooltip: '重新生成预览',
                  icon: const GlyphIcon(AppGlyphs.refresh, size: 19),
                  onPressed: _previewLoading ? null : _generatePreview,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Container(
              width: double.infinity,
              color: scheme.surfaceContainerLow,
              child: _previewContent(context),
            ),
          ),
          if (_previewLoading) const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _previewContent(BuildContext context) {
    if (_previewError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _previewError!,
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote.of(context),
          ),
        ),
      );
    }
    final preview = _preview;
    if (preview == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: 220, child: const LinearProgressIndicator()),
              const SizedBox(height: 12),
              Text(
                '正在生成预览…',
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.memory(
          preview,
          width: double.infinity,
          fit: BoxFit.fitWidth,
          alignment: Alignment.topCenter,
          cacheWidth: 900,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}
