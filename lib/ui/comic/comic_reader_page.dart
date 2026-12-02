import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../local_store.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../app_scope.dart';

class ComicReaderPage extends StatefulWidget {
  const ComicReaderPage({
    super.key,
    required this.store,
    required this.drama,
    required this.episodes,
    required this.initialIndex,
    this.resume = false,
  });
  final LocalStore store;
  final Drama drama;
  final List<Episode> episodes;
  final int initialIndex;
  final bool resume;

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage> {
  late int _chapterIndex = widget.initialIndex;
  List<ComicPage> _pages = const [];
  final _paths = <int, String>{};
  final _errors = <int, String>{};
  final _loadingPages = <int>{};
  final _pageKeys = <int, GlobalKey>{};
  final _zoomedPages = <int>{};
  String? _error;
  bool _loading = true;
  bool _paged = false;
  int _currentPage = 0;
  int _generation = 0;
  final _scrollController = ScrollController();
  PageController? _pageController;
  Timer? _saveTimer;

  Episode get _episode => widget.episodes[_chapterIndex];
  bool get _hasPrevious => _chapterIndex > 0;
  bool get _hasNext => _chapterIndex + 1 < widget.episodes.length;

  bool _started = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _loadChapter(resume: widget.resume);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _saveProgress();
    _scrollController.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  Future<void> _loadChapter({bool resume = false}) async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _pages = const [];
      _paths.clear();
      _errors.clear();
      _loadingPages.clear();
      _pageKeys.clear();
      _zoomedPages.clear();
      _currentPage = 0;
    });
    try {
      final pages = await AppScope.of(
        context,
      ).repository.comicPages(widget.drama, _episode);
      if (!mounted || generation != _generation) return;
      var startPage = 0;
      if (resume) {
        final watch = widget.store.watched(widget.drama.id);
        if (watch != null && watch.episode == _episode.number) {
          startPage = watch.position.round().clamp(0, pages.length - 1);
        }
      }
      setState(() {
        _pages = pages;
        _loading = false;
        _currentPage = startPage;
      });
      _pageController?.dispose();
      _pageController = PageController(initialPage: startPage);
      _ensurePage(startPage);
      _prefetch(startPage);
      _saveProgress();
      if (!_paged && startPage > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToPage(startPage, animate: false);
        });
      }
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  void _switchChapter(int index) {
    if (index < 0 || index >= widget.episodes.length) return;
    _saveProgress();
    setState(() => _chapterIndex = index);
    _loadChapter();
  }

  Future<void> _ensurePage(int index) async {
    if (index < 0 || index >= _pages.length) return;
    if (_paths.containsKey(index) || _loadingPages.contains(index)) return;
    _loadingPages.add(index);
    final generation = _generation;
    try {
      final path = await AppScope.of(
        context,
      ).repository.comicPageImage(widget.drama, _pages[index]);
      if (!mounted || generation != _generation) return;
      setState(() {
        _paths[index] = path;
        _errors.remove(index);
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _errors[index] = error.toString());
    } finally {
      _loadingPages.remove(index);
    }
  }

  void _prefetch(int from) {
    for (var i = from + 1; i <= from + 6 && i < _pages.length; i++) {
      unawaited(_ensurePage(i));
    }
  }

  void _retryPage(int index) {
    setState(() => _errors.remove(index));
    unawaited(_ensurePage(index));
  }

  void _setCurrentPage(int page) {
    if (page == _currentPage || page < 0 || page >= _pages.length) return;
    setState(() => _currentPage = page);
    _ensurePage(page);
    _prefetch(page);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _saveProgress);
  }

  void _saveProgress() {
    if (_pages.isEmpty) return;
    unawaited(
      widget.store.saveWatch(
        WatchEntry(
          drama: widget.drama,
          episode: _episode.number,
          position: _currentPage.toDouble(),
          duration: _pages.length.toDouble(),
          updatedAt: DateTime.now(),
        ),
        quiet: true,
      ),
    );
  }

  void _onScroll() {
    if (_paged || _pages.isEmpty) return;
    final viewportTop = MediaQuery.paddingOf(context).top + kToolbarHeight;
    var current = _currentPage;
    for (var i = 0; i < _pages.length; i++) {
      final keyContext = _pageKeys[i]?.currentContext;
      if (keyContext == null) continue;
      final box = keyContext.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top <= viewportTop + 120) {
        current = i;
      } else {
        break;
      }
    }
    if (current != _currentPage) _setCurrentPage(current);
  }

  void _scrollToPage(int page, {bool animate = true}) {
    final keyContext = _pageKeys[page]?.currentContext;
    if (keyContext == null) return;
    Scrollable.ensureVisible(
      keyContext,
      alignment: 0,
      duration: animate ? const Duration(milliseconds: 300) : Duration.zero,
    );
  }

  void _onPageZoomChanged(int index, bool zoomed) {
    if (!mounted) return;
    final changed = zoomed
        ? _zoomedPages.add(index)
        : _zoomedPages.remove(index);
    if (changed) setState(() {});
  }

  void _toggleMode() {
    _zoomedPages.clear();
    setState(() => _paged = !_paged);
    if (_paged) {
      _pageController?.dispose();
      _pageController = PageController(initialPage: _currentPage);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToPage(_currentPage, animate: false);
      });
    }
  }

  Widget _pageContent(int index, {required bool scrollable}) {
    final path = _paths[index];
    if (path == null) {
      final placeholder = _errors.containsKey(index)
          ? _pageError(index)
          : _pageLoading(index);
      return scrollable
          ? Center(child: SingleChildScrollView(child: placeholder))
          : placeholder;
    }
    return _ZoomablePage(
      scrollable: scrollable,
      onZoomChanged: (zoomed) => _onPageZoomChanged(index, zoomed),
      child: Image.file(
        File(path),
        width: double.infinity,
        fit: BoxFit.fitWidth,
        errorBuilder: (context, error, stack) => _pageError(index, error),
      ),
    );
  }

  Widget _pageLoading(int index) {
    _ensurePage(index);
    return const SizedBox(
      height: 480,
      child: Center(child: CircularProgressIndicator()),
    );
  }

  Widget _pageError(int index, [Object? detail]) {
    final message = _errors[index] ?? detail?.toString();
    return SizedBox(
      height: 320,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.broken_image_rounded, size: 40),
            const SizedBox(height: 12),
            Text(zh('这一页加载失败')),
            if (message != null && message.isNotEmpty) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  message,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: () => _retryPage(index),
              child: Text(zh('重试')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scrollBody() {
    return ListView.builder(
      controller: _scrollController,
      physics: _zoomedPages.isEmpty
          ? null
          : const NeverScrollableScrollPhysics(),
      itemCount: _pages.length + 1,
      itemBuilder: (context, index) {
        if (index == _pages.length) return _chapterFooter();
        _pageKeys[index] ??= GlobalKey();
        return KeyedSubtree(
          key: _pageKeys[index],
          child: _pageContent(index, scrollable: false),
        );
      },
    );
  }

  Widget _pagedBody() {
    return PageView.builder(
      controller: _pageController,
      physics: _zoomedPages.isEmpty
          ? const PageScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      itemCount: _pages.length,
      onPageChanged: _setCurrentPage,
      itemBuilder: (context, index) {
        return _pageContent(index, scrollable: true);
      },
    );
  }

  Widget _chapterFooter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 40),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _hasPrevious
                  ? () => _switchChapter(_chapterIndex - 1)
                  : null,
              child: Text(zh('上一话')),
            ),
          ),
          Expanded(
            child: FilledButton(
              onPressed: _hasNext
                  ? () => _switchChapter(_chapterIndex + 1)
                  : null,
              child: Text(zh('下一话')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          '${widget.drama.title} · ${_episode.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: zh(_paged ? '上下滚动' : '左右翻页'),
            onPressed: _pages.isEmpty ? null : _toggleMode,
            icon: Icon(
              _paged ? Icons.view_day_rounded : Icons.view_carousel_rounded,
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 44,
                      color: Colors.white70,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: () => _loadChapter(),
                      child: Text(zh('重试')),
                    ),
                  ],
                ),
              ),
            )
          : _paged
          ? _pagedBody()
          : _scrollBody(),
      bottomNavigationBar: _pages.isEmpty
          ? null
          : Material(
              color: Colors.black,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: zh('上一话'),
                        onPressed: _hasPrevious
                            ? () => _switchChapter(_chapterIndex - 1)
                            : null,
                        color: Colors.white,
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      Expanded(
                        child: Text(
                          '${_currentPage + 1} / ${_pages.length}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: zh('下一话'),
                        onPressed: _hasNext
                            ? () => _switchChapter(_chapterIndex + 1)
                            : null,
                        color: Colors.white,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// One comic page with pinch-to-zoom, pan while zoomed, and double-tap
/// toggling between 1x and [_ZoomablePageState._doubleTapScale].
///
/// At 1x panning is disabled so the surrounding scroll view / page view
/// keeps handling single-finger drags; once zoomed in, [onZoomChanged]
/// reports true so the parent can lock its own scrolling and let this
/// widget pan instead.
class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({
    super.key,
    required this.child,
    required this.onZoomChanged,
    this.scrollable = false,
  });

  final Widget child;
  final ValueChanged<bool> onZoomChanged;

  /// Paged mode wraps the image in a vertical scroll view so pages taller
  /// than the viewport can still be scrolled at 1x.
  final bool scrollable;

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage>
    with SingleTickerProviderStateMixin {
  static const double _minScale = 1.0;
  static const double _maxScale = 4.0;
  static const double _doubleTapScale = 2.5;
  static const double _zoomEpsilon = 0.01;

  final _controller = TransformationController();
  final _viewerKey = GlobalKey();
  late final AnimationController _animController;
  Offset? _doubleTapPosition;
  bool _zoomed = false;
  double _animFromScale = _minScale;
  double _animToScale = _minScale;
  Offset _animFromOffset = Offset.zero;
  Offset _animToOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    )..addListener(_onAnimTick);
  }

  @override
  void dispose() {
    _animController.dispose();
    _controller.dispose();
    if (_zoomed) {
      final callback = widget.onZoomChanged;
      WidgetsBinding.instance.addPostFrameCallback((_) => callback(false));
    }
    super.dispose();
  }

  double get _scale => _controller.value.getMaxScaleOnAxis();

  void _syncZoomState() {
    final zoomed = _scale > _minScale + _zoomEpsilon;
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
    widget.onZoomChanged(zoomed);
  }

  void _onAnimTick() {
    final t = Curves.easeOut.transform(_animController.value);
    final scale = _animFromScale + (_animToScale - _animFromScale) * t;
    final offset = Offset.lerp(_animFromOffset, _animToOffset, t)!;
    _controller.value = Matrix4.identity()
      ..translateByDouble(offset.dx, offset.dy, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1);
    if (_animController.isCompleted) _syncZoomState();
  }

  void _animateTo(double targetScale, Offset targetOffset) {
    final matrix = _controller.value;
    _animFromScale = matrix.getMaxScaleOnAxis();
    _animFromOffset = Offset(matrix.storage[12], matrix.storage[13]);
    _animToScale = targetScale;
    _animToOffset = targetOffset;
    _animController.forward(from: 0);
  }

  void _toggleZoom() {
    if (_scale > _minScale + _zoomEpsilon) {
      _animateTo(_minScale, Offset.zero);
      return;
    }
    final tap = _doubleTapPosition;
    final box = _viewerKey.currentContext?.findRenderObject() as RenderBox?;
    if (tap == null || box == null || !box.hasSize) {
      _animateTo(_doubleTapScale, Offset.zero);
      return;
    }
    final size = box.size;
    final center = Offset(size.width / 2, size.height / 2);
    // The current transform is (near-)identity here, so the tapped point
    // in viewport coordinates is also the scene point; move it to the
    // viewport center at the target scale, then clamp so the scaled
    // page still covers the viewport.
    final offset = _clampOffset(
      center - tap * _doubleTapScale,
      _doubleTapScale,
      size,
    );
    _animateTo(_doubleTapScale, offset);
  }

  Offset _clampOffset(Offset offset, double scale, Size size) {
    return Offset(
      offset.dx.clamp(size.width * (1 - scale), 0.0).toDouble(),
      offset.dy.clamp(size.height * (1 - scale), 0.0).toDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.scrollable
        ? Center(
            child: SingleChildScrollView(
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              child: widget.child,
            ),
          )
        : widget.child;
    return GestureDetector(
      onDoubleTapDown: (details) => _doubleTapPosition = details.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        key: _viewerKey,
        transformationController: _controller,
        minScale: _minScale,
        maxScale: _maxScale,
        panEnabled: _zoomed,
        scaleEnabled: true,
        onInteractionStart: (_) {
          _animController.stop();
          _syncZoomState();
        },
        onInteractionUpdate: (_) => _syncZoomState(),
        onInteractionEnd: (_) => _syncZoomState(),
        child: content,
      ),
    );
  }
}
