import 'dart:async';

import 'package:flutter/foundation.dart';

import 'code_cover.dart';
import 'core_bridge.dart';
import 'follow_state.dart';
import 'local_store.dart';
import 'models.dart';

const episodeGroupSize = 30;

class DramaDetails extends ChangeNotifier {
  DramaDetails(this.repository, this.store, Drama drama)
    : _drama = repository.catalogUpdates.current(drama),
      _epoch = store.profileEpoch {
    store.addListener(_notify);
    load();
  }
  final AppRepository repository;
  final LocalStore store;
  final int _epoch;
  Drama _drama;
  List<Episode> _episodes = const [];
  List<DramaSeason> _seasons = const [];
  List<CastMember> _cast = const [];
  String _warning = '';
  String? _error;
  bool _loading = false;
  int _group = 0;
  int _generation = 0;
  bool _disposed = false;

  Drama get drama => _drama;
  List<Episode> get episodes => _episodes;
  List<DramaSeason> get seasons => _seasons;
  List<CastMember> get cast => _cast;
  String get warning => _warning;
  String? get error => _error;
  bool get loading => _loading;
  bool get allowed =>
      store.profileEpoch == _epoch && store.allowsSource(_drama.source);
  WatchEntry? get watch => allowed ? store.watched(_drama.id) : null;
  int get resumeIndex => resumeEpisodeIndex(_episodes, watch);
  int? get currentIndex {
    final number = watch?.episode;
    final index = _episodes.indexWhere((episode) => episode.number == number);
    return index < 0 ? null : index;
  }

  int get groupCount => (_episodes.length / episodeGroupSize).ceil();
  int get group => _group;
  List<Episode> get groupEpisodes => episodesIn(_group);

  List<Episode> episodesIn(int group) =>
      _episodes.skip(group * episodeGroupSize).take(episodeGroupSize).toList();

  String groupLabel(int group) {
    final start = group * episodeGroupSize;
    final end = (start + episodeGroupSize).clamp(0, _episodes.length) - 1;
    return '${_episodes[start].number}-${_episodes[end].number}';
  }

  void selectGroup(int group) {
    if (group == _group || group < 0 || group >= groupCount) return;
    _group = group;
    _notify();
  }

  Future<void> load() async {
    if (!allowed) return;
    final generation = ++_generation;
    _loading = true;
    _error = null;
    _notify();
    if (!_seasons.any((season) => season.drama.id == _drama.id)) {
      unawaited(_loadSeasons(generation));
    }
    try {
      final detail = await repository.detail(_drama);
      if (!_current(generation)) return;
      _drama = repository.catalogUpdates.current(_drama).merge(detail.drama);
      _episodes = detail.episodes;
      _cast = detail.cast;
      _warning = detail.warning;
      _group = groupCount == 0 ? 0 : resumeIndex ~/ episodeGroupSize;
      _loading = false;
      _notify();
      repository.catalogUpdates.publish(_drama, retryCover: true);
      unawaited(store.refreshDrama(_drama).catchError((Object _) {}));
      unawaited(_resolveShareCover(generation));
      unawaited(_supplement(generation));
    } catch (error) {
      if (!_current(generation)) return;
      _error = error.toString();
      _loading = false;
      _notify();
      repository.catalogUpdates.publish(_drama, retryCover: true);
    }
  }

  Future<void> _loadSeasons(int generation) async {
    try {
      final seasons = await repository.seasons(_drama);
      if (!_current(generation)) return;
      _seasons = seasons;
      _notify();
    } catch (_) {}
  }

  Future<void> selectSeason(DramaSeason season) async {
    if (!allowed || season.drama.id == _drama.id) return;
    _drama = repository.catalogUpdates.current(season.drama);
    _episodes = const [];
    _cast = const [];
    _warning = '';
    _group = 0;
    _notify();
    await load();
  }

  /// 分享封面補完：目錄標題入面冇番號嘅項目（例如 PikPak 分享
  /// 連接，標題只係「分享 <id>」），詳情頁載入後用第一集標題
  /// （檔名入面有番號）去查封面，查到就當係呢個項目嘅封面，
  /// 記入 per-drama 快取（等下次喺目錄見到都有封面），同時
  /// publish 俾探索頁 feed 同詳情頁封面更新。一個分享通常得
  /// 一段片，第一集嘅封面就係代表；多段唔同番號嘅片唔做每集
  /// 封面（集數結構冇封面欄位，嗰個係更大嘅改動）。
  Future<void> _resolveShareCover(int generation) async {
    if (_drama.cover.isNotEmpty || _episodes.isEmpty) return;
    final firstTitle = _episodes.first.title.trim();
    if (firstTitle.isEmpty) return;
    String? url;
    try {
      url = await codeCoverResolver(store).resolveFromTitle(firstTitle);
    } catch (_) {
      return;
    }
    if (url == null || url.isEmpty || !_current(generation)) return;
    if (_drama.cover.isNotEmpty) return;
    try {
      await store.cacheDramaCover(
        CodeCoverResolver.dramaCoverKey(_drama),
        url,
      );
    } catch (_) {}
    if (!_current(generation)) return;
    _drama = _drama.copyWith(cover: url);
    _notify();
    repository.catalogUpdates.publish(_drama, retryCover: true);
    unawaited(store.refreshDrama(_drama).catchError((Object _) {}));
  }

  Future<void> _supplement(int generation) async {
    try {
      final fresh = await repository.supplementMetadata(_drama);
      if (fresh == null || !_current(generation)) return;
      _drama = _drama.merge(fresh);
      _notify();
      repository.catalogUpdates.publish(_drama);
      await store.refreshDrama(_drama);
    } catch (_) {}
  }

  bool _current(int generation) =>
      !_disposed && generation == _generation && allowed;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    store.removeListener(_notify);
    super.dispose();
  }
}
