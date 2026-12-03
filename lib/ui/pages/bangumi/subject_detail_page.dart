import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants.dart';
import '../../../core/errors.dart';
import '../../../data/models/bangumi_client.dart';
import '../../../state/app_state.dart';
import '../../../state/board_controller.dart';
import '../../glyphs.dart';
import '../../widgets/bangumi_image.dart';

class SubjectDetailPage extends StatefulWidget {
  const SubjectDetailPage({
    super.key,
    required this.subjectId,
    this.initialTitle = '',
    this.boardController,
    this.boardItemKey,
  });

  final int subjectId;
  final String initialTitle;

  /// 从谱内条目打开时传入，允许直接改本地评分。
  final BoardController? boardController;
  final String? boardItemKey;

  @override
  State<SubjectDetailPage> createState() => _SubjectDetailPageState();
}

class _SubjectDetailPageState extends State<SubjectDetailPage> {
  BangumiSubjectDetail? _detail;
  List<BangumiEpisode> _episodes = [];
  List<BangumiCharacter> _characters = [];
  List<BangumiStaff> _staff = [];
  List<BangumiRelation> _relations = [];
  List<BangumiComment> _comments = [];
  BangumiMyCollection? _myCollection;
  bool _loading = true;
  bool _showAllEpisodes = false;
  bool _updatingCollection = false;
  String? _collectionError;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _collectionError = null;
    });
    final app = context.read<AppState>();
    try {
      final detail = await app.bangumi.getSubjectDetail(widget.subjectId);
      if (detail == null) throw ApiException('条目不存在或接口返回为空。');
      // 附属接口失败不应导致整张详情页空白。
      Future<T> fallback<T>(Future<T> task, T empty) async {
        try {
          return await task;
        } catch (_) {
          return empty;
        }
      }
      final results = await Future.wait<Object?>([
        fallback(app.bangumi.getEpisodes(widget.subjectId), <BangumiEpisode>[]),
        fallback(app.bangumi.getCharacters(widget.subjectId), <BangumiCharacter>[]),
        fallback(app.bangumi.getStaff(widget.subjectId), <BangumiStaff>[]),
        fallback(app.bangumi.getRelations(widget.subjectId), <BangumiRelation>[]),
        fallback(app.bangumi.getComments(widget.subjectId), <BangumiComment>[]),
        _loadMyCollection(app),
      ]);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _episodes = results[0] as List<BangumiEpisode>;
        _characters = results[1] as List<BangumiCharacter>;
        _staff = results[2] as List<BangumiStaff>;
        _relations = results[3] as List<BangumiRelation>;
        _comments = results[4] as List<BangumiComment>;
        _myCollection = results[5] as BangumiMyCollection?;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '加载条目失败：$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<BangumiMyCollection?> _loadMyCollection(AppState app) async {
    try {
      return await app.bangumi.getMyCollection(widget.subjectId);
    } catch (error) {
      // 附属资料失败不阻塞详情，但绝不把读取失败当作未收藏。
      _collectionError = '读取收藏失败：$error';
      return null;
    }
  }

  Future<void> _updateCollection(
    AppState app, {
    required int type,
    required int rate,
  }) async {
    if (_updatingCollection) return;
    if (_collectionError != null) return;
    setState(() {
      _updatingCollection = true;
      _collectionError = null;
    });
    try {
      if (app.webSession.isLoggedIn && app.webSession.username != null) {
        final tokenAccount = await app.bangumi.getMe();
        if (tokenAccount?.username.toLowerCase() !=
            app.webSession.username!.toLowerCase()) {
          throw AuthException('Bangumi 令牌账号与网页登录账号不同，请重新登录');
        }
      }
      await app.bangumi.updateMyCollection(
        widget.subjectId,
        type: type,
        rate: rate,
      );
      final fresh = await app.bangumi.getMyCollection(widget.subjectId);
      if (!mounted) return;
      setState(
        () => _myCollection = fresh ?? BangumiMyCollection(type: type, rate: rate),
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _collectionError = error is AuthException
            ? error.message
            : '更新 Bangumi 收藏失败：$error',
      );
    } finally {
      if (mounted) setState(() => _updatingCollection = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final detail = _detail;
    return PrismScaffold(
      bar: PreferredSize(
        preferredSize: const Size.fromHeight(pageToolbarHeight),
        child: AppBar(
          leading: IconButton(
            icon: const GlyphIcon(Glyphs.chevronBack),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            detail?.displayTitle.isNotEmpty == true
                ? detail!.displayTitle
                : (widget.initialTitle.isEmpty ? '条目详情' : widget.initialTitle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              tooltip: '在 Bangumi 打开',
              icon: const GlyphIcon(AppGlyphs.link, size: 20),
              onPressed: () => launchUrl(
                Uri.parse('https://bgm.tv/subject/${widget.subjectId}'),
                mode: LaunchMode.externalApplication,
              ),
            ),
            IconButton(
              tooltip: '刷新',
              icon: const GlyphIcon(AppGlyphs.refresh, size: 20),
              onPressed: _loading ? null : _load,
            ),
          ],
        ),
      ),
      body: _loading
          ? const _DetailLoading()
          : _error != null
          ? _DetailError(message: _error!, onRetry: _load)
          : _body(detail!, app),
    );
  }

  Widget _body(BangumiSubjectDetail detail, AppState app) {
    final scheme = context.colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        context.contentTopPadding + 8,
        16,
        context.bottomInset + 28,
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 112,
                height: 160,
                child: BangumiImage(
                  url: detail.coverUrl,
                  logicalWidth: 112,
                  placeholderText: detail.displayTitle,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    detail.displayTitle,
                    style: AppTextStyle.title2.of(context, emphasized: true),
                  ),
                  if (detail.nameCn.isNotEmpty &&
                      detail.nameCn != detail.name) ...[
                    const SizedBox(height: 4),
                    Text(
                      detail.name,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: 10),
                  if (detail.score != null)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          detail.score!.toStringAsFixed(1),
                          style: AppTextStyle.title1
                              .of(context, emphasized: true)
                              .copyWith(color: scheme.primary),
                        ),
                        const SizedBox(width: 6),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${detail.rank != null ? '#${detail.rank} · ' : ''}'
                            '${detail.ratingTotal} 人评分',
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (detail.platform.isNotEmpty)
                        _MetaText(text: detail.platform),
                      if (detail.date.isNotEmpty) _MetaText(text: detail.date),
                      if (detail.eps != null && detail.eps! > 0)
                        _MetaText(text: '${detail.eps} 话'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (detail.tags.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final tag in detail.tags.take(10))
                Chip(label: '${tag.name} ${tag.count}'),
            ],
          ),
        ],
        if (widget.boardController != null && widget.boardItemKey != null) ...[
          const SizedBox(height: 12),
          _localRatingSection(),
        ],
        const SizedBox(height: 12),
        _bangumiCollectionSection(app),
        const SizedBox(height: 14),
        _Section(
          title: '简介',
          child: Text(
            detail.summary.trim().isEmpty ? '暂无简介。' : detail.summary.trim(),
            style: AppTextStyle.footnote.of(context).copyWith(height: 1.65),
          ),
        ),
        if (detail.infobox.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Section(
            title: '信息',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in detail.infobox.entries.take(14))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 72,
                          child: Text(
                            entry.key,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            entry.value,
                            style: AppTextStyle.caption1.of(context),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (detail.ratingCounts.isNotEmpty) ...[
          const SizedBox(height: 12),
          _ratingDistributionSection(detail),
        ],
        if (_relations.isNotEmpty) ...[
          const SizedBox(height: 12),
          _relationsSection(),
        ],
        if (_episodes.isNotEmpty) ...[
          const SizedBox(height: 12),
          _episodesSection(detail),
        ],
        if (_characters.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Section(
            title: '角色',
            child: SizedBox(
              height: 152,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _characters.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final character = _characters[index];
                  return SizedBox(
                    width: 82,
                    child: PressRegion(
                      onTap: () => launchUrl(
                        Uri.parse('https://bgm.tv/character/${character.id}'),
                        mode: LaunchMode.externalApplication,
                      ),
                      shape: AppShape.md,
                      child: Column(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 82,
                              height: 108,
                              child: BangumiImage(
                                url: character.image,
                                logicalWidth: 82,
                                placeholderText: character.name,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            character.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption2.of(context),
                          ),
                          Text(
                            character.relation,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        if (_staff.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Section(
            title: '制作人员',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final staff in _staff.take(30))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            staff.name,
                            style: AppTextStyle.caption1.of(context),
                          ),
                        ),
                        Text(
                          staff.relation,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (_comments.isNotEmpty) ...[
          const SizedBox(height: 12),
          _commentsSection(),
        ],
        const SizedBox(height: 16),
        Text(
          '谱内评分只保存在本机；Bangumi 收藏与评分需要个人令牌，否则可点右上角在网页操作。',
          style: AppTextStyle.caption2
              .of(context)
              .copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  /// 从谱内条目打开时，直接改本机评分。
  Widget _localRatingSection() {
    final controller = widget.boardController!;
    final key = widget.boardItemKey!;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final item = controller.board.itemByKey(key);
        if (item == null) return const SizedBox.shrink();
        return _Section(
          title: '谱内评分',
          child: Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (var rate = 10; rate >= 1; rate--)
                Chip(
                  label: '$rate',
                  selected: item.effectiveRate == rate,
                  onPressed: () => controller.setRate(
                    key,
                    item.effectiveRate == rate ? null : rate,
                  ),
                ),
              Chip(
                label: '未评',
                selected: item.effectiveRate == 0,
                onPressed: () => controller.setRate(key, null),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Bangumi 收藏状态与评分；需要个人令牌（v0 API 写操作）。
  Widget _bangumiCollectionSection(AppState app) {
    final scheme = context.colorScheme;
    if (!app.bangumi.hasToken) {
      return _Section(
        title: 'Bangumi 收藏',
        child: Text(
          '用个人令牌登录后，可以直接在这里改 Bangumi 收藏状态和评分。',
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(color: scheme.onSurfaceVariant, height: 1.5),
        ),
      );
    }
    final current = _myCollection;
    final currentType = current?.type ?? 0;
    final currentRate = current?.rate ?? 0;
    return _Section(
      title: 'Bangumi 收藏',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final entry in kBangumiCollectionTypes.entries)
                Chip(
                  label: entry.value,
                  selected: currentType == entry.key,
                  onPressed: _updatingCollection
                      ? null
                      : () => _updateCollection(
                          app,
                          type: entry.key,
                          rate: currentRate,
                        ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (var rate = 10; rate >= 1; rate--)
                Chip(
                  label: '$rate',
                  selected: currentRate == rate,
                  onPressed: _updatingCollection
                      ? null
                      : () => _updateCollection(
                          app,
                          type: currentType == 0 ? 3 : currentType,
                          rate: rate,
                        ),
                ),
              Chip(
                label: '未评',
                selected: currentRate == 0,
                onPressed: _updatingCollection
                    ? null
                    : () => _updateCollection(
                        app,
                        type: currentType == 0 ? 3 : currentType,
                        rate: 0,
                      ),
              ),
            ],
          ),
          if (_updatingCollection) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
          if (_collectionError != null) ...[
            const SizedBox(height: 8),
            Text(
              _collectionError!,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '评分和收藏会同步到 Bangumi 账号。',
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _ratingDistributionSection(BangumiSubjectDetail detail) {
    final scheme = context.colorScheme;
    var maxCount = 1;
    for (final count in detail.ratingCounts.values) {
      if (count > maxCount) maxCount = count;
    }
    return _Section(
      title: '评分分布 · ${detail.ratingTotal} 人',
      child: Column(
        children: [
          for (var score = 10; score >= 1; score--)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.5),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      '$score',
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final count = detail.ratingCounts[score] ?? 0;
                        final width =
                            constraints.maxWidth * (count / maxCount);
                        return Stack(
                          children: [
                            Container(
                              height: 7,
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            Container(
                              width: width,
                              height: 7,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  SizedBox(
                    width: 46,
                    child: Text(
                      '${detail.ratingCounts[score] ?? 0}',
                      textAlign: TextAlign.right,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _relationsSection() {
    final scheme = context.colorScheme;
    return _Section(
      title: '关联条目',
      child: SizedBox(
        height: 184,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _relations.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (context, index) {
            final relation = _relations[index];
            return SizedBox(
              width: 92,
              child: PressRegion(
                onTap: () => BaseNavigator.push<void>(
                  context,
                  SubjectDetailPage(
                    subjectId: relation.id,
                    initialTitle: relation.displayTitle,
                  ),
                ),
                shape: AppShape.md,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 92,
                        height: 128,
                        child: BangumiImage(
                          url: relation.coverUrl,
                          logicalWidth: 92,
                          placeholderText: relation.displayTitle,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      relation.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2.of(context),
                    ),
                    Text(
                      relation.relation,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _commentsSection() {
    final scheme = context.colorScheme;
    return _Section(
      title: '短评',
      child: Column(
        children: [
          for (final comment in _comments.take(10))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipOval(
                    child: SizedBox(
                      width: 30,
                      height: 30,
                      child: BangumiImage(
                        url: comment.avatar,
                        logicalWidth: 30,
                        placeholderText: comment.displayName,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                comment.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.caption1.of(context)
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (comment.rate > 0) ...[
                              const SizedBox(width: 6),
                              Text(
                                '${comment.rate} 分',
                                style: AppTextStyle.caption2.of(context)
                                    .copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ],
                          ],
                        ),
                        if (comment.comment.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            comment.comment.trim(),
                            style: AppTextStyle.footnote
                                .of(context)
                                .copyWith(height: 1.55),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _episodesSection(BangumiSubjectDetail detail) {
    final scheme = context.colorScheme;
    final groups = <int, List<BangumiEpisode>>{0: [], 1: [], 2: [], 3: []};
    for (final episode in _episodes) {
      (groups[episode.type] ??= []).add(episode);
    }
    final labels = {0: '章节', 1: 'SP', 2: 'OP', 3: 'ED'};
    return _Section(
      title: '章节 · ${_episodes.length}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final type in [0, 1, 2, 3])
            if (groups[type]!.isNotEmpty) ...[
              if (type != 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Text(
                    labels[type]!,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
              for (final episode
                  in (type == 0 && !_showAllEpisodes
                      ? groups[type]!.take(24)
                      : groups[type]!))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 34,
                        child: Text(
                          _episodeNumber(episode),
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              episode.displayName,
                              style: AppTextStyle.caption1.of(context),
                            ),
                            Text(
                              [
                                if (episode.name.isNotEmpty &&
                                    episode.nameCn.isNotEmpty)
                                  episode.name,
                                if (episode.airDate.isNotEmpty) episode.airDate,
                                if (episode.duration.isNotEmpty)
                                  episode.duration,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption2
                                  .of(context)
                                  .copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          if (!_showAllEpisodes && groups[0]!.length > 24)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _showAllEpisodes = true),
                child: Text('显示全部 ${groups[0]!.length} 话'),
              ),
            ),
        ],
      ),
    );
  }

  static String _episodeNumber(BangumiEpisode episode) {
    final sort = episode.sort;
    if (sort == sort.roundToDouble()) return '${sort.toInt()}';
    return sort.toStringAsFixed(1);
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
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: AppTextStyle.subheadline.of(context, emphasized: true),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.text});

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

class _DetailLoading extends StatelessWidget {
  const _DetailLoading();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(width: 220, child: LinearProgressIndicator()),
    );
  }
}

class _DetailError extends StatelessWidget {
  const _DetailError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: scheme.error),
            ),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
