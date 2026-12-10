import 'dart:async';

import 'core_bridge.dart';
import 'models.dart';

class CoverRequest {
  CoverRequest._(this._start);
  final Future<String> Function() _start;
  final _result = Completer<String>();
  Timer? _delay;
  bool _cancelled = false;

  /// 共用同一請求嘅持有者數：在途去重嗰陣多個 CoverImage 可以拎
  /// 返同一個 CoverRequest；cancel() 只減數，減到 0 先真正取消，
  /// 免得其中一個 tile 離屏就拖累仲睇緊同一張封面嘅 tile。
  int _holders = 1;

  Future<String> get file => _result.future;

  void cancel() {
    if (_cancelled || _result.isCompleted) return;
    if (--_holders > 0) return;
    _cancelled = true;
    _delay?.cancel();
    CoverLoader._waiting.remove(this);
    CoverLoader._inFlight.removeWhere((_, request) => identical(request, this));
  }

  void _run() {
    CoverLoader._running++;
    _start()
        .then(_result.complete, onError: _result.completeError)
        .whenComplete(() {
          CoverLoader._running--;
          CoverLoader._inFlight.removeWhere(
            (_, request) => identical(request, this),
          );
          CoverLoader._drain();
        });
  }
}

abstract final class CoverLoader {
  static const _limit = 6;
  static const _delay = Duration(milliseconds: 150);
  static final _waiting = <CoverRequest>[];
  static final _inFlight = <String, CoverRequest>{};
  static var _running = 0;

  static Future<String>? cached(AppRepository repository, Drama drama) =>
      repository.coverCached(drama) ? repository.cover(drama) : null;

  static CoverRequest request(AppRepository repository, Drama drama) {
    final key = '${drama.id}\u0000${drama.cover}';
    // 在途去重：同一個 drama（id＋cover）已有未完成嘅請求，回返
    // 同一個 CoverRequest，唔好開第二個 repository.cover()。
    // 已取消／已完成嘅唔計，落去開新請求。
    final existing = _inFlight[key];
    if (existing != null &&
        !existing._cancelled &&
        !existing._result.isCompleted) {
      existing._holders++;
      return existing;
    }
    final request = CoverRequest._(() => repository.cover(drama));
    _inFlight[key] = request;
    request._delay = Timer(_delay, () {
      if (request._cancelled) return;
      _waiting.add(request);
      _drain();
    });
    return request;
  }

  static void _drain() {
    while (_running < _limit && _waiting.isNotEmpty) {
      _waiting.removeLast()._run();
    }
  }
}
