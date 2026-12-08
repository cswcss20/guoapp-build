import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../code_cover.dart';
import '../../core_bridge.dart';
import '../../cover_loader.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../cover_blur.dart';
import 'motion/motion_widgets.dart';

const vipGold = Color(0xFFF6C86B);
const onVipGold = Color(0xFF40300D);

// 封面裁切方向由模組在 manifest 的 coverAlign 申報（"right"/"left"），
// 經站源註冊表查回；未申報時置中裁切。
Alignment _coverAlignment(String source) {
  switch (SourceSite.byId(source).coverAlign) {
    case 'right':
      return Alignment.centerRight;
    case 'left':
      return Alignment.centerLeft;
    default:
      return Alignment.center;
  }
}

/// 模組申報的版本標籤（例如中文字幕、無碼流出）：封面左上角小 pill，
/// 最多顯示 2 個，文字跟用戶繁簡設定轉換。內容完全由模組決定，
/// app 不寫死任何關鍵字。
class VersionBadges extends StatelessWidget {
  const VersionBadges({super.key, required this.badges});
  final List<String> badges;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final badge in badges.take(2))
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xB3000000),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              zhContent(badge),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
          ),
        ),
    ],
  );
}

class VipBadge extends StatelessWidget {
  const VipBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: vipGold,
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Text(
      'VIP',
      style: TextStyle(
        color: onVipGold,
        fontSize: 11,
        fontWeight: FontWeight.w800,
        height: 1.2,
      ),
    ),
  );
}

class DramaCover extends StatelessWidget {
  const DramaCover({
    super.key,
    required this.drama,
    this.radius = 12,
    this.details = true,
    this.rank,
    this.showScore = false,
    this.exploreBlur = false,
    this.store,
  });
  final Drama drama;
  final double radius;
  final bool details;
  final bool exploreBlur;
  final bool showScore;
  final int? rank;
  // 番號查封面用：有 store 先會喺冇封面時按標題番號查 MissAV；
  // 冇 store（例如下載／追劇頁）就唔查，行為不變。
  final LocalStore? store;
  static const imagesDisabled = bool.fromEnvironment('DISABLE_REMOTE_IMAGES');

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.movie_creation_outlined,
          size: 36,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
    Widget image = Stack(
      fit: StackFit.expand,
      children: [
        placeholder,
        if (!imagesDisabled && drama.id.isNotEmpty)
          CoverImage(
            key: ValueKey('${drama.id}\u0000${drama.cover}'),
            drama: drama,
            repository: AppScope.of(context).repository,
            store: store,
            placeholder: placeholder,
            // 潮流AV 等來源的縮圖是橫幅 DVD 封面（主體在右邊三分一），2:3 直身
            // 卡片置中裁切會切走主體；模組在 manifest 申報 coverAlign 後
            // 按申報方向裁切，顯示對應部分。其他來源的封面維持置中。
            alignment: _coverAlignment(drama.source),
          ),
      ],
    );
    final blurred =
        (CoverBlurScope.of(context)?.blurs(drama, explore: exploreBlur) ??
            false) ||
        (AdultCoverBlurScope.of(context)?.blurs(drama) ?? false);
    image = ImageFiltered(
      enabled: blurred,
      imageFilter: ImageFilter.blur(
        sigmaX: 16,
        sigmaY: 16,
        tileMode: TileMode.clamp,
      ),
      child: image,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          image,
          if (details)
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xC7000000)],
                  ),
                ),
              ),
            ),
          if (details && (drama.badge.isNotEmpty || drama.episodes > 0))
            Positioned(
              left: 9,
              bottom: 9,
              child: Text(
                drama.badge.isNotEmpty ? drama.badge : '共 ${drama.episodes} 集',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          if (details && showScore && drama.score.isNotEmpty)
            Positioned(
              right: 9,
              bottom: 9,
              child: Text(
                drama.score,
                style: const TextStyle(
                  color: Color(0xFFFFC542),
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (details && drama.vip)
            Positioned(
              left: rank == null ? 8 : null,
              right: rank == null ? null : 8,
              top: 8,
              child: const VipBadge(),
            ),
          if (rank case final rank?)
            Positioned(left: 0, top: 0, child: RankBadge(rank: rank)),
          if (details && drama.badges.isNotEmpty)
            Positioned(
              left: 8,
              // 左上角已有 RankBadge（左上）或 VipBadge（無 rank 時左上）
              // 就向下讓位，避免重疊。
              top: (rank != null || drama.vip) ? 34 : 8,
              child: VersionBadges(badges: drama.badges),
            ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                  width: 0.8,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class RankBadge extends StatelessWidget {
  const RankBadge({super.key, required this.rank});
  final int rank;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final top = rank <= 3;
    return Container(
      constraints: const BoxConstraints(minWidth: 28),
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: !top
            ? const Color(0x8C000000)
            : theme.brightness == Brightness.dark
            ? theme.colorScheme.inversePrimary
            : theme.colorScheme.primary,
        borderRadius: const BorderRadius.only(bottomRight: Radius.circular(10)),
      ),
      child: Text(
        '$rank',
        style: TextStyle(
          color: Colors.white,
          fontSize: top ? 15 : 13,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}

class CoverImage extends StatefulWidget {
  const CoverImage({
    super.key,
    required this.drama,
    required this.repository,
    required this.placeholder,
    this.retryable = true,
    this.alignment = Alignment.center,
    this.store,
  });
  final Drama drama;
  final AppRepository repository;
  final Widget placeholder;
  final bool retryable;
  final AlignmentGeometry alignment;
  // 番號查封面用：冇封面時先會查；null 就唔查。
  final LocalStore? store;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> {
  static const _decodeWidth = 440;
  CoverRequest? _request;
  Future<String>? _file;
  String? _known;
  int _revision = 0;
  bool _failed = false;
  bool _retryOnFailure = false;
  bool _retryQueued = false;
  String? _failedPath;
  // 呢張圖係咪番號查返嚟（MissAV jacket）：只有 drama 本身冇封面
  // 嗰陣先會行 _coverFromCode，所以 drama.cover 為空就係番號封面；
  // 有封面嘅永遠係模組自己嗰張。直圖卡上面番號封面只顯示右面
  // （正面主圖），正常封面唔受影響。
  bool _fromCodeCover = false;

  @override
  void initState() {
    super.initState();
    _revision = widget.repository.catalogUpdates.coverRevision(widget.drama.id);
    widget.repository.catalogUpdates.addListener(_metadataChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.catalogUpdates.removeListener(_metadataChanged);
      widget.repository.catalogUpdates.addListener(_metadataChanged);
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.drama.source != widget.drama.source) {
      _failed = _retryOnFailure = false;
      _failedPath = null;
      _revision = widget.repository.catalogUpdates.coverRevision(
        widget.drama.id,
      );
      _load();
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    widget.repository.catalogUpdates.removeListener(_metadataChanged);
    super.dispose();
  }

  void _load() {
    _request?.cancel();
    _request = null;
    _fromCodeCover = widget.drama.cover.isEmpty;
    _known = widget.repository.knownCover(widget.drama);
    _file = CoverLoader.cached(widget.repository, widget.drama);
    if (_file != null) return;
    if (widget.drama.cover.isEmpty) {
      // 冇封面：試下按番號查封面（先睇詳情頁記低嘅 per-drama
      // 快取，再按標題番號查 MissAV）。查到先顯示，查唔到就
      // 維持佔位（同以前冇封面一樣）。有封面嘅項目唔行呢度。
      _file = _coverFromCode(widget.drama);
      return;
    }
    final request = _request = CoverLoader.request(
      widget.repository,
      widget.drama,
    );
    _file = request.file;
  }

  /// 冇封面嗰陣先查：per-drama 快取 → 標題番號 → MissAV。
  /// 查唔到就拋錯，等 FutureBuilder 出返以前嘅重試掣。
  Future<String> _coverFromCode(Drama drama) async {
    final store = widget.store;
    if (store == null) throw AppFailure('海报暂不可用');
    final cached = store.dramaCoverCached(
      CodeCoverResolver.dramaCoverKey(drama),
    );
    if (cached != null && cached.isNotEmpty) {
      return widget.repository.cover(drama.copyWith(cover: cached));
    }
    final url = await codeCoverResolver(
      store,
    ).resolveFromTitle(drama.title);
    if (url == null || url.isEmpty) throw AppFailure('海报暂不可用');
    return widget.repository.cover(drama.copyWith(cover: url));
  }

  void _metadataChanged() {
    final revision = widget.repository.catalogUpdates.coverRevision(
      widget.drama.id,
    );
    if (revision == _revision) return;
    _revision = revision;
    _retryOnFailure = true;
    if (_failed) _queueRetry();
  }

  void _queueRetry() {
    if (_retryQueued || !_retryOnFailure) return;
    _retryQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retryQueued = false;
      if (!mounted || !_retryOnFailure) return;
      _retryOnFailure = false;
      _retry(_failedPath);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _retry(String? path) async {
    if (path != null) {
      await ResizeImage.resizeIfNeeded(
        _decodeWidth,
        null,
        FileImage(File(path)),
      ).evict();
    }
    if (!mounted) return;
    _request?.cancel();
    final current = widget.repository.catalogUpdates.current(widget.drama);
    setState(() {
      _request = null;
      _known = null;
      _failed = _retryOnFailure = false;
      _failedPath = null;
      // 重試嗰張圖嘅來源跟返最新嗰個 drama：冇封面就係番號查返嚟嗰張。
      _fromCodeCover = current.cover.isEmpty;
      _file = widget.repository.cover(current, force: true);
    });
  }

  Widget _failure(String? path) {
    _failed = true;
    _failedPath = path;
    if (_retryOnFailure) _queueRetry();
    if (!widget.retryable) return widget.placeholder;
    return Center(
      child: IconButton(
        tooltip: '重试海报',
        onPressed: () => _retry(path),
        icon: Icon(
          Icons.refresh_rounded,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // 直圖容器（闊 < 高）先裁右邊：番號查返嚟嘅成張 jacket 左邊
      // 係背面文字、右邊先係正面主圖，BoxFit.cover＋centerRight
      // 等直圖卡淨係見到最右邊。橫圖容器（闊 >= 高）成張啱好
      // 顯示到，唔裁。約束未定時當直圖（目錄直圖卡係主場景）。
      final portrait =
          !constraints.hasBoundedWidth ||
          !constraints.hasBoundedHeight ||
          constraints.maxWidth < constraints.maxHeight;
      return FutureBuilder<String>(
        future: _file,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            final known = _known;
            return known == null
                ? widget.placeholder
                : _image(known, portrait);
          }
          if (snapshot.hasError || !snapshot.hasData) return _failure(null);
          return _image(snapshot.data!, portrait);
        },
      );
    },
  );

  Widget _image(String path, bool portrait) => Image.file(
    File(path),
    fit: BoxFit.cover,
    // 只限番號查返嚟嘅封面喺直圖卡裁右邊；正常封面（連模組
    // 申報嘅 coverAlign）同橫圖模式一律唔受影響。
    alignment: _fromCodeCover && portrait
        ? Alignment.centerRight
        : widget.alignment,
    cacheWidth: _decodeWidth,
    excludeFromSemantics: true,
    frameBuilder: fadeInFrameBuilder,
    errorBuilder: (_, _, _) => _failure(path),
  );
}
