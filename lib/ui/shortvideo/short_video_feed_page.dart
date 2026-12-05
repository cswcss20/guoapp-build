import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../detail/detail_page.dart';
import '../shell/app_shell.dart';
import '../theme/motion.dart';
import '../widgets/cover_image.dart';
import '../widgets/focus_ring.dart';

/// 豎屏短視頻 feed：一頁一條片，上下滑切換，自動播放當前條。
///
/// 數據沿用現有合約：清單係 [DramaFeed]（catalogPage 分頁），每條片
/// detail() 攞單一 episode 再 resolve() 攞串流，模組只係申報
/// shortVideo 旗標。播放器池只保留 prev/current/next 三個實例，
/// next 預先 resolve＋open 暫停，滑出窗口即 dispose 並 release
/// 串流 session，防低階裝置解碼器/記憶體爆。
///
/// 核心 resolve() 會 bump 全域序號並取消在途 resolve，所以
/// detail+resolve 一律經單一 async 隊列串行，絕不並發。
class ShortVideoFeedPage extends StatefulWidget {
  const ShortVideoFeedPage({
    super.key,
    required this.store,
    required this.source,
    required this.feed,
    this.initialIndex = 0,
    this.categoryName = '',
    this.bottomInset = 0,
    this.immersiveTop = false,
  });
  final LocalStore store;
  final SourceSite source;
  final DramaFeed feed;
  final int initialIndex;
  final String categoryName;

  /// 影片全屏鋪底時，底部浮動導覽列遮住嘅高度：標題/操作列/進度條
  /// 要抬高咁多先唔會俾導覽列擋住（短視頻主標籤頁傳入）。
  final double bottomInset;

  /// 父層自己疊咗頂部來源標籤時開：唔再出自己嘅標題列
  /// （返回掣喺可 pop 時照出）。
  final bool immersiveTop;

  @override
  State<ShortVideoFeedPage> createState() => _ShortVideoFeedPageState();
}

class _ShortVideoFeedPageState extends State<ShortVideoFeedPage>
    with WidgetsBindingObserver {
  AppRepository? _repository;
  late final PageController _pager;
  int _index = 0;
  bool _muted = false;
  bool _userPaused = false;
  bool _suspended = false;

  /// 自己所屬分頁/路由係咪真係顯示緊。初始當隱藏，直到
  /// didChangeDependencies 證實可見先放行，防 IndexedStack 喺
  /// 背景分頁 build 時誤判可見而自動播放。
  bool _tabHidden = true;

  /// 係咪曾經真係可見過：未可見過之前唔建立任何播放器
  /// （feed 數據預載照行，播放器池等首次可見先啟動）。
  bool _activated = false;
  bool _detailOpen = false;
  bool _advanceWhenLoaded = false;
  bool _disposed = false;

  /// 撳一下暫停/播放時中央閃一下嘅圖示（IG 式）。
  IconData? _flashIcon;
  Timer? _flashTimer;

  /// 桌面方向鍵/滾輪翻頁嘅焦點：唔用 autofocus，改喺真係
  /// 可見時先 requestFocus，防背景分頁喺 IndexedStack 入面搶焦點。
  final _focusNode = FocusNode();

  /// detail+resolve 串行隊列：核心 resolve 會取消在途 resolve，
  /// 並發呼叫會互相踩死，所以所有解析都排隊逐個做。
  Future<void> _queue = Future<void>.value();

  final _details = <String, DramaDetail>{};
  final _clips = <int, _ClipPlayer>{};

  DramaFeed get _feed => widget.feed;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex < 0 ? 0 : widget.initialIndex;
    _pager = PageController(initialPage: _index);
    _muted = widget.store.shortVideoMuted;
    WidgetsBinding.instance.addObserver(this);
    _feed.addListener(_feedChanged);
    widget.store.addListener(_storeChanged);
    if (_feed.items.isEmpty && !_feed.loading) {
      unawaited(_feed.reload());
    }
  }

  /// 自己呢個實例係咪真係顯示緊。
  ///
  /// 舊邏輯用全域 [ShellVisibleTab]，而且 explore/shortVideo 兩個
  /// 分頁都當「唔隱藏」：IndexedStack 入面探索頁內嵌嘅 feed 同
  /// 短視頻標籤頁嘅 feed 同時存在，兩個都會誤判可見，背景嗰個
  /// 照樣建立播放器自動播（開 app 未去短視頻 tab 就有聲就係咁嚟）。
  /// 而家優先用逐分頁嘅 [ShellTabVisible] 分清自己屬於邊個分頁；
  /// push 入嚟嘅 feed（搜尋）就睇自己條路由係咪最頂。
  bool _computeHidden() {
    if (!ShellForeground.of(context)) return true;
    final perTab = ShellTabVisible.maybeOf(context);
    // push 入嚟嘅 feed 都要跟自己分頁走：分頁切走咗，就算佢
    // 喺自己 Navigator 入面係最頂路由，都唔可以繼續播。
    if (perTab != null && !perTab) return true;
    final route = ModalRoute.of(context);
    if (route?.isFirst == false) {
      return !(route?.isCurrent ?? true);
    }
    if (perTab != null) return false;
    final tab = ShellVisibleTab.maybeOf(context);
    if (tab != null) {
      // 冇逐分頁資訊時：探索頁內嵌 feed 只喺探索分頁先算可見。
      return tab != AppTab.explore;
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository ??= AppScope.of(context).repository;
    // 探索頁同短視頻標籤頁都掛喺 shell 嘅 IndexedStack 入面，
    // 切走標籤頁面唔會 dispose，要自己停聲；由搜尋 push 入嚟嘅
    // feed 唔係第一層路由，唔受標籤可見性影響。
    final hidden = _computeHidden();
    if (hidden != _tabHidden) {
      _tabHidden = hidden;
      if (hidden) {
        _pauseAll();
      } else {
        final firstActivation = !_activated;
        _activated = true;
        _ensureWindow(_index);
        if (!_userPaused && !_suspended && !_detailOpen) {
          _playCurrent();
        }
        if (firstActivation) _requestFocusWhenVisible();
      }
    } else if (!hidden) {
      _activated = true;
      _ensureWindow(_index);
    }
  }

  void _requestFocusWhenVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tabHidden || _disposed) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _flashTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _feed.removeListener(_feedChanged);
    widget.store.removeListener(_storeChanged);
    for (final clip in _clips.values) {
      _saveHistory(clip);
      clip.dispose(_repository);
    }
    _clips.clear();
    _pager.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_suspended) {
        _suspended = false;
        if (!_userPaused && !_detailOpen) _playCurrent();
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _suspended = true;
      _pauseAll();
    }
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  void _feedChanged() {
    if (!mounted) return;
    final items = _feed.items;
    if (items.isNotEmpty && _index >= items.length) {
      _index = items.length - 1;
      if (_pager.hasClients) _pager.jumpToPage(_index);
    }
    setState(() {});
    _ensureWindow(_index);
    if (!_tabHidden &&
        _advanceWhenLoaded &&
        _index + 1 < items.length) {
      _advanceWhenLoaded = false;
      unawaited(_goTo(_index + 1));
    }
  }

  // ---- 播放器池 ----

  /// 保證 [center-1, center+1] 窗口內嘅片都已解析/預載，
  /// 窗口外嘅播放器即刻釋放。
  void _ensureWindow(int center) {
    // 未首次可見 / 而家隱藏緊：一律唔建立播放器、唔解析串流。
    // feed 數據預載唔受影響（initState/_feedChanged 照行）。
    if (_disposed || _repository == null || !_activated || _tabHidden) {
      return;
    }
    final items = _feed.items;
    for (final index in _clips.keys.toList()) {
      if (index < center - 1 || index > center + 1) {
        final clip = _clips.remove(index)!;
        _saveHistory(clip);
        clip.dispose(_repository);
      }
    }
    for (var index = center - 1; index <= center + 1; index++) {
      if (index < 0 || index >= items.length) continue;
      _ensureClip(index);
    }
    if (items.length - center <= 3 && _feed.canLoadMore) {
      unawaited(_feed.loadMore());
    }
  }

  void _ensureClip(int index) {
    final existing = _clips[index];
    // 已有實例（載入中/就緒/出錯）唔重複解析；出錯嘅等使用者撳重試
    // （_retryClip 會將狀態撥返 idle 再入嚟）。
    if (existing != null && existing.state != _ClipState.idle) return;
    final drama = _feed.items[index];
    final clip = existing ?? _ClipPlayer(drama: drama);
    _clips[index] = clip;
    clip.state = _ClipState.loading;
    clip.error = '';
    unawaited(
      _enqueue(() => _loadClip(index, clip)).catchError((Object _) {}),
    );
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final run = _queue.then((_) => task());
    // 隊列本身唔可以因為一條片失敗就斷鏈。
    _queue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _loadClip(int index, _ClipPlayer clip) async {
    final repository = _repository;
    if (repository == null || _disposed) return;
    try {
      var detail = _details[clip.drama.id];
      if (detail == null) {
        detail = await repository.detail(clip.drama);
        _details[clip.drama.id] = detail;
      }
      if (_disposed || !identical(_clips[index], clip)) return;
      if (detail.episodes.isEmpty) {
        throw AppFailure(zh('暂无可播放的内容'));
      }
      final episode = detail.episodes.first;
      final plan = await repository.resolve(detail.drama, episode);
      if (_disposed || !identical(_clips[index], clip)) {
        unawaited(
          repository.release(plan.session).catchError((Object _) {}),
        );
        return;
      }
      if (plan.verify.isNotEmpty) {
        unawaited(
          repository.release(plan.session).catchError((Object _) {}),
        );
        throw AppFailure(zh('需要浏览器验证，请到详情页完成验证'));
      }
      if (plan.url.isEmpty) {
        unawaited(
          repository.release(plan.session).catchError((Object _) {}),
        );
        throw AppFailure(zh('站源未返回播放地址，请重试'));
      }
      clip.attach(detail, episode, plan);
      await clip.player.setVolume(_muted ? 0 : 100);
      await clip.player.open(
        Media(plan.url, httpHeaders: plan.headers),
        play: false,
      );
      if (_disposed || !identical(_clips[index], clip)) return;
      clip.state = _ClipState.ready;
      clip.bindStreams(
        onCompleted: () => _clipCompleted(index),
        onError: (error) {
          if (_disposed || !identical(_clips[index], clip)) return;
          clip.state = _ClipState.error;
          clip.error = '$error';
          if (mounted) setState(() {});
        },
      );
      if (mounted) setState(() {});
      if (index == _index &&
          !_userPaused &&
          !_suspended &&
          !_detailOpen &&
          _activated &&
          !_tabHidden) {
        unawaited(clip.player.play());
      }
    } catch (error) {
      if (_disposed || !identical(_clips[index], clip)) return;
      clip.state = _ClipState.error;
      clip.error = '$error';
      if (mounted) setState(() {});
    }
  }

  void _retryClip(int index) {
    if (_tabHidden || !_activated) return;
    final clip = _clips[index];
    if (clip == null) return;
    clip.reset(_repository);
    clip.state = _ClipState.idle;
    _ensureClip(index);
    if (mounted) setState(() {});
  }

  void _clipCompleted(int index) {
    if (_disposed || _tabHidden || index != _index) return;
    final clip = _clips[index];
    if (clip != null) _saveHistory(clip);
    if (index + 1 < _feed.items.length) {
      unawaited(_goTo(index + 1));
    } else if (_feed.hasMore) {
      _advanceWhenLoaded = true;
      unawaited(_feed.loadMore());
    }
  }

  // ---- 翻頁 / 播放控制 ----

  Future<void> _goTo(int index) async {
    if (index < 0 || index >= _feed.items.length) return;
    if (!_pager.hasClients) return;
    await _pager.animateToPage(
      index,
      duration: Motion.of(context, Motion.medium),
      curve: Motion.standard,
    );
  }

  void _pageChanged(int index) {
    final previous = _clips[_index];
    if (previous != null && index != _index) _saveHistory(previous);
    _index = index;
    _userPaused = false;
    _pauseAll();
    _ensureWindow(index);
    _playCurrent();
    if (mounted) setState(() {});
  }

  void _playCurrent() {
    if (_tabHidden || !_activated) return;
    final clip = _clips[_index];
    if (clip == null || clip.state != _ClipState.ready) return;
    unawaited(clip.player.play());
  }

  void _pauseAll() {
    for (final clip in _clips.values) {
      if (clip.state == _ClipState.ready) unawaited(clip.player.pause());
    }
  }

  void _togglePlay() {
    if (_tabHidden || !_activated) return;
    final clip = _clips[_index];
    if (clip == null || clip.state != _ClipState.ready) return;
    final player = clip.player;
    if (player.state.playing) {
      _userPaused = true;
      unawaited(player.pause());
      _flash(Icons.pause_rounded);
    } else {
      _userPaused = false;
      if (player.state.completed) {
        unawaited(player.seek(Duration.zero));
      }
      unawaited(player.play());
      _flash(Icons.play_arrow_rounded);
    }
    if (mounted) setState(() {});
  }

  void _flash(IconData icon) {
    _flashTimer?.cancel();
    _flashIcon = icon;
    _flashTimer = Timer(const Duration(milliseconds: 550), () {
      _flashIcon = null;
      if (mounted) setState(() {});
    });
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    unawaited(
      widget.store.setShortVideoMuted(_muted).catchError((Object _) {}),
    );
    for (final clip in _clips.values) {
      unawaited(clip.player.setVolume(_muted ? 0 : 100));
    }
  }

  void _saveHistory(_ClipPlayer clip) {
    final episode = clip.episode;
    if (episode == null || clip.state != _ClipState.ready) return;
    final position = clip.player.state.position.inMilliseconds / 1000;
    final duration = clip.player.state.duration.inMilliseconds / 1000;
    if (position <= 0 && duration <= 0) return;
    unawaited(
      widget.store
          .saveWatch(
            WatchEntry(
              drama: clip.detail?.drama ?? clip.drama,
              episode: episode.number,
              position: position,
              duration: duration,
              updatedAt: DateTime.now(),
            ),
            quiet: true,
          )
          .catchError((Object _) {}),
    );
  }

  // ---- 右側操作列 ----

  void _toggleFavorite(Drama drama) {
    unawaited(
      widget.store.toggleFavorite(drama).catchError((Object _) {}),
    );
  }

  Future<void> _openDetail(Drama drama) async {
    if (_detailOpen) return;
    _detailOpen = true;
    _pauseAll();
    try {
      await openPage<void>(
        context,
        (_) => DetailPage(store: widget.store, drama: drama),
      );
    } finally {
      _detailOpen = false;
      if (mounted && !_userPaused && !_suspended) _playCurrent();
    }
  }

  Future<void> _share(Drama drama) async {
    final text = '${drama.title} · ${widget.source.displayName}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(zh('已复制'))));
  }

  /// 桌面端滾輪：一格翻一屏，同推薦流一致。
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta = event.scrollDelta.dy;
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      unawaited(_goTo(_index + (delta > 0 ? 1 : -1)));
    });
  }

  // ---- 介面 ----

  @override
  Widget build(BuildContext context) {
    final items = _feed.items;
    // 全屏沉浸：影片鋪滿成個畫面（包括狀態列底下），頂/底覆蓋層
    // 自己用 viewPadding 避開系統列；狀態列圖示固定淺色。
    // 探索頁內嵌時唔強制（頂部仲有探索頁自己嘅淺色欄）。
    final fullBleed =
        widget.immersiveTop || Navigator.of(context).canPop();
    final scaffold = Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (items.isEmpty) _emptyState() else _pagerView(items),
          _topBar(),
          if (_feed.loadingMore)
            Positioned(
              left: 0,
              right: 0,
              top: MediaQuery.viewPaddingOf(context).top,
              child: const LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
    return fullBleed
        ? AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: scaffold,
          )
        : scaffold;
  }

  Widget _emptyState() {
    if (_feed.loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              zh('正在加载'),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.videocam_off_outlined,
              size: 40,
              color: Colors.white54,
            ),
            const SizedBox(height: 16),
            Text(
              _feed.error.isNotEmpty ? _feed.error : zh('这里还没有内容'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => unawaited(_feed.reload(force: true)),
              child: Text(zh('重试')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pagerView(List<Drama> items) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            unawaited(_goTo(_index + 1)),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            unawaited(_goTo(_index - 1)),
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            unawaited(_goTo(_index + 1)),
        const SingleActivator(LogicalKeyboardKey.pageUp): () =>
            unawaited(_goTo(_index - 1)),
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: false,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            scrollbars: false,
            dragDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.mouse,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
              PointerDeviceKind.trackpad,
            },
          ),
          child: PageView.builder(
            controller: _pager,
            scrollDirection: Axis.vertical,
            itemCount: items.length,
            onPageChanged: _pageChanged,
            itemBuilder: (context, index) => Listener(
              onPointerSignal: _wheel,
              child: _page(index, items[index]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(int index, Drama drama) {
    final clip = _clips[index];
    final current = index == _index;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Colors.black,
          child: clip != null && clip.state == _ClipState.ready
              ? _videoLayer(clip, drama)
              : _cover(drama),
        ),
        if (clip == null || clip.state == _ClipState.loading)
          const Center(child: CircularProgressIndicator()),
        if (clip != null && clip.state == _ClipState.error)
          _errorOverlay(index, clip),
        if (current &&
            clip != null &&
            clip.state == _ClipState.ready &&
            _userPaused)
          const Center(
            child: Icon(
              Icons.play_arrow_rounded,
              size: 72,
              color: Colors.white70,
            ),
          ),
        if (current && _flashIcon != null)
          Center(
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .45),
                  shape: BoxShape.circle,
                ),
                child: Icon(_flashIcon, size: 56, color: Colors.white),
              ),
            ),
          ),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: current ? _togglePlay : null,
          ),
        ),
        _meta(drama),
        _rail(drama),
        if (clip != null && clip.state == _ClipState.ready)
          Positioned(
            left: 0,
            right: 0,
            bottom: widget.bottomInset,
            child: _progress(clip),
          ),
      ],
    );
  }

  /// 豎片 cover 鋪滿；橫片唔裁切，改 contain＋封面模糊底（IG 式）。
  Widget _videoLayer(_ClipPlayer clip, Drama drama) {
    return StreamBuilder<VideoParams>(
      stream: clip.player.stream.videoParams,
      initialData: clip.player.state.videoParams,
      builder: (context, snapshot) {
        final params = snapshot.data;
        final width = params?.dw ?? 0;
        final height = params?.dh ?? 0;
        final landscape = width > 0 && height > 0 && width / height >= 1.0;
        final video = Video(
          controller: clip.controller,
          controls: NoVideoControls,
          fill: Colors.black,
          fit: landscape ? BoxFit.contain : BoxFit.cover,
          pauseUponEnteringBackgroundMode: false,
        );
        if (!landscape) return video;
        return Stack(
          fit: StackFit.expand,
          children: [
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: _cover(drama),
            ),
            ColoredBox(color: Colors.black.withValues(alpha: .35)),
            video,
          ],
        );
      },
    );
  }

  Widget _cover(Drama drama) {
    if (DramaCover.imagesDisabled || drama.id.isEmpty) {
      return const SizedBox.expand();
    }
    return CoverImage(
      key: ValueKey('${drama.id}\u0000${drama.cover}'),
      drama: drama,
      repository: AppScope.of(context).repository,
      placeholder: const ColoredBox(color: Colors.black),
      retryable: false,
    );
  }

  Widget _errorOverlay(int index, _ClipPlayer clip) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 36,
              color: Colors.white54,
            ),
            const SizedBox(height: 12),
            Text(
              zh('这一条暂时无法播放'),
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
            if (clip.error.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                clip.error,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ],
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => _retryClip(index),
              child: Text(zh('重试')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    final canPop = Navigator.of(context).canPop();
    // 短視頻主標籤頁自己疊來源標籤，呢度唔再出標題列；
    // 只有 push 入嚟（搜尋）時先需要返回掣。
    if (widget.immersiveTop && !canPop) return const SizedBox.shrink();
    // 內嵌（探索頁）時父層已避開狀態列，唔使再加頂距。
    final topInset = canPop || widget.immersiveTop
        ? MediaQuery.viewPaddingOf(context).top
        : 0.0;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black54, Colors.transparent],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, topInset + 4, 8, 12),
          child: Row(
            children: [
              if (canPop)
                FocusRing(
                  radius: 999,
                  child: IconButton(
                    tooltip: zh('返回'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                    color: Colors.white,
                  ),
                ),
              if (!widget.immersiveTop)
                Expanded(
                  child: Text(
                    widget.categoryName.isEmpty
                        ? widget.source.displayName
                        : '${widget.source.displayName} · ${widget.categoryName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _meta(Drama drama) {
    final tags = drama.tags.where((tag) => tag.trim().isNotEmpty).toList();
    return Positioned(
      left: 14,
      right: 84,
      bottom: 22 + widget.bottomInset,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (drama.category.isNotEmpty)
              Text(
                drama.category,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                ),
              ),
            const SizedBox(height: 4),
            Text(
              zhContent(drama.title),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                height: 1.4,
                shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
              ),
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                tags.map((tag) => '#$tag').join(' '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: .75),
                  fontSize: 12,
                  shadows: const [
                    Shadow(color: Colors.black54, blurRadius: 6),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _rail(Drama drama) {
    final favorite = widget.store.isFavorite(drama.id);
    return Positioned(
      right: 10,
      bottom: 88 + widget.bottomInset,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _railButton(
            icon: _muted
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            label: zh(_muted ? '取消静音' : '静音'),
            active: _muted,
            onPressed: _toggleMute,
          ),
          const SizedBox(height: 18),
          _railButton(
            icon: favorite
                ? Icons.star_rounded
                : Icons.star_border_rounded,
            label: zh(favorite ? '已收藏' : '收藏'),
            active: favorite,
            onPressed: () => _toggleFavorite(drama),
          ),
          const SizedBox(height: 18),
          _railButton(
            icon: Icons.info_outline_rounded,
            label: zh('详情'),
            active: false,
            onPressed: () => unawaited(_openDetail(drama)),
          ),
          const SizedBox(height: 18),
          _railButton(
            icon: Icons.share_rounded,
            label: zh('分享'),
            active: false,
            onPressed: () => unawaited(_share(drama)),
          ),
        ],
      ),
    );
  }

  Widget _railButton({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onPressed,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FocusRing(
          radius: 999,
          child: IconButton(
            tooltip: label,
            onPressed: onPressed,
            icon: Icon(icon),
            color: active ? Colors.amber : Colors.white,
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: .32),
              minimumSize: const Size(48, 48),
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
          ),
        ),
      ],
    );
  }

  Widget _progress(_ClipPlayer clip) {
    return StreamBuilder<Duration>(
      stream: clip.player.stream.position,
      initialData: clip.player.state.position,
      builder: (context, snapshot) {
        final position = snapshot.data ?? Duration.zero;
        final duration = clip.player.state.duration;
        final value = duration.inMilliseconds <= 0
            ? 0.0
            : (position.inMilliseconds / duration.inMilliseconds).clamp(
                0.0,
                1.0,
              );
        return LinearProgressIndicator(
          value: value,
          minHeight: 3,
          backgroundColor: Colors.white24,
        );
      },
    );
  }
}

enum _ClipState { idle, loading, ready, error }

/// 池入面一條片嘅播放器：細 buffer（短片唔使 256MB），
/// dispose 時 release 串流 session 還畀核心。
class _ClipPlayer {
  _ClipPlayer({required this.drama})
    : player = Player(
        configuration: const PlayerConfiguration(
          bufferSize: 32 * 1024 * 1024,
          logLevel: MPVLogLevel.error,
        ),
      ) {
    controller = VideoController(player);
  }

  final Drama drama;
  final Player player;
  late final VideoController controller;
  _ClipState state = _ClipState.idle;
  String error = '';
  DramaDetail? detail;
  Episode? episode;
  PlaybackPlan? plan;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _bound = false;

  void attach(DramaDetail detail, Episode episode, PlaybackPlan plan) {
    this.detail = detail;
    this.episode = episode;
    this.plan = plan;
  }

  void bindStreams({
    required VoidCallback onCompleted,
    required void Function(Object error) onError,
  }) {
    if (_bound) return;
    _bound = true;
    _subscriptions.add(
      player.stream.completed.listen((completed) {
        if (completed) onCompleted();
      }),
    );
    _subscriptions.add(player.stream.error.listen(onError));
  }

  /// 重試前清走舊 session（播放器實例保留，重新 open）。
  void reset(AppRepository? repository) {
    final session = plan?.session ?? '';
    plan = null;
    if (session.isNotEmpty && repository != null) {
      unawaited(repository.release(session).catchError((Object _) {}));
    }
  }

  void dispose(AppRepository? repository) {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    reset(repository);
    unawaited(player.dispose());
  }
}
