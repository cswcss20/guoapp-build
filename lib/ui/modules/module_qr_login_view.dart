import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core_bridge.dart';
import '../../library_login.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../widgets/focus_ring.dart';

/// 泛用掃碼登入（模組 manifest auth type='qr'）：模組出
/// authQr/authQrPoll/authQrCancel 三個頂層 export，app 彈
/// 二維碼對話框、每 2 秒輪詢一次，確認後經通用
/// sourceAccount(source, 'setCookies', ...) 寫回模組（同瀏覽器
/// 登入保存 Cookie 嗰條路，唔另起爐灶），再刷新模組帳號狀態。
/// 泛用於任何申報此登入方式的模組，唔綁死個別站源。
Future<Map<String, dynamic>?> showModuleQrLogin(
  BuildContext context,
  String source,
) => showDialog<Map<String, dynamic>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ModuleQrLoginDialog(source: source),
);

class QrAuthButton extends StatelessWidget {
  const QrAuthButton({
    super.key,
    required this.source,
    this.style,
    this.label,
    this.onSaved,
  });

  final String source;
  final ButtonStyle? style;
  final String? label;
  final VoidCallback? onSaved;

  @override
  Widget build(BuildContext context) {
    final text =
        label ?? SourceSite.byId(source).effectiveAuth?.entryLabel ?? '扫码登录';
    return FocusRing(
      radius: 20,
      child: FilledButton.tonalIcon(
        style: style,
        onPressed: () async {
          final status = await showModuleQrLogin(context, source);
          if (status != null && status['loggedIn'] == true) {
            onSaved?.call();
          }
        },
        icon: const Icon(Icons.qr_code_scanner_rounded),
        label: Text(zh(text)),
      ),
    );
  }
}

/// authQr() 回傳：image 係 data:image/png;base64,... 二維碼圖，
/// token 係輪詢憑證，expiresInSec 係二維碼有效秒數。
class _QrCode {
  const _QrCode({
    required this.image,
    required this.token,
    required this.expiresInSec,
    required this.hint,
  });

  factory _QrCode.fromJson(Map<String, dynamic> json) {
    final image = (json['image'] as String? ?? '').trim();
    if (!image.startsWith('data:image/')) {
      throw const FormatException('模块未返回有效的二维码图片');
    }
    final comma = image.indexOf(',');
    if (comma < 0) {
      throw const FormatException('模块未返回有效的二维码图片');
    }
    final token = (json['token'] as String? ?? '').trim();
    if (token.isEmpty) {
      throw const FormatException('模块未返回扫码凭证');
    }
    return _QrCode(
      image: base64Decode(image.substring(comma + 1)),
      token: token,
      expiresInSec: json['expiresInSec'] is num
          ? (json['expiresInSec'] as num).toInt()
          : 0,
      hint: (json['hint'] as String? ?? '').trim(),
    );
  }

  final Uint8List image;
  final String token;
  final int expiresInSec;
  final String hint;
}

/// authQrPoll(token) 回傳：status 係 pending/scanned/confirmed/
/// expired/error；confirmed 時 cookies 係登入 Cookie 清單，
/// account.name 係帳號名（可選），message 係模組附帶說明。
class _QrPoll {
  const _QrPoll({
    required this.status,
    required this.cookies,
    required this.accountName,
    required this.message,
  });

  factory _QrPoll.fromJson(Map<String, dynamic> json) {
    final cookies = <Map<String, dynamic>>[];
    for (final row in json['cookies'] as List? ?? const []) {
      if (row is Map) cookies.add(Map<String, dynamic>.from(row));
    }
    final account = json['account'];
    return _QrPoll(
      status: (json['status'] as String? ?? '').trim(),
      cookies: cookies,
      accountName: account is Map
          ? (account['name'] as String? ?? '').trim()
          : '',
      message: (json['message'] as String? ?? '').trim(),
    );
  }

  final String status;
  final List<Map<String, dynamic>> cookies;
  final String accountName;
  final String message;
}

enum _QrPhase { loading, ready, scanned, expired, error, saving }

class _ModuleQrLoginDialog extends StatefulWidget {
  const _ModuleQrLoginDialog({required this.source});

  final String source;

  @override
  State<_ModuleQrLoginDialog> createState() => _ModuleQrLoginDialogState();
}

class _ModuleQrLoginDialogState extends State<_ModuleQrLoginDialog> {
  Timer? _poll;
  _QrCode? _code;
  DateTime? _deadline;
  var _phase = _QrPhase.loading;
  var _remainingSec = 0;
  String _message = '';
  var _cancelSent = false;
  var _saved = false;

  AppRepository get _repository => AppScope.of(context).repository;

  /// 輪詢間隔（契約固定 2 秒）；逾時用模組回傳嘅 expiresInSec，
  /// 冇回／唔合理時預設 120 秒，上限 600 秒。
  static const _pollInterval = Duration(seconds: 2);
  static const _defaultTimeoutSec = 120;
  static const _maxTimeoutSec = 600;

  @override
  void initState() {
    super.initState();
    _fetchQr();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _cancelRemote();
    super.dispose();
  }

  /// 通知模組取消未完成嘅掃碼（可選 export，未導出時核心吞錯；
  /// 關閉／重新取得時盡力通知，失敗唔阻流程）。
  void _cancelRemote() {
    final code = _code;
    if (code == null || _cancelSent || _saved) return;
    _cancelSent = true;
    unawaited(
      _repository
          .authQrCancel(widget.source, code.token)
          .catchError((Object _) => <String, dynamic>{}),
    );
  }

  Future<void> _fetchQr() async {
    _cancelRemote();
    _poll?.cancel();
    setState(() {
      _phase = _QrPhase.loading;
      _code = null;
      _message = '';
    });
    try {
      final code = _QrCode.fromJson(await _repository.authQr(widget.source));
      // _cancelSent 要重置：新 token 未取消過，關閉時先要通知模組。
      _cancelSent = false;
      final timeoutSec = code.expiresInSec > 0
          ? code.expiresInSec.clamp(1, _maxTimeoutSec)
          : _defaultTimeoutSec;
      if (!mounted) return;
      setState(() {
        _code = code;
        _deadline = DateTime.now().add(Duration(seconds: timeoutSec));
        _remainingSec = timeoutSec;
        _phase = _QrPhase.ready;
      });
      _schedulePoll();
    } catch (failure) {
      if (mounted) {
        setState(() {
          _phase = _QrPhase.error;
          _message = '$failure';
        });
      }
    }
  }

  /// 排下一次輪詢：上一次完成先排，唔用 Timer.periodic——
  /// 輪詢未返就唔會重疊再調，confirmed 唔會觸發兩次保存。
  void _schedulePoll() {
    _poll?.cancel();
    _poll = Timer(_pollInterval, () async {
      await _pollOnce();
      if (!mounted) return;
      if (_phase == _QrPhase.ready || _phase == _QrPhase.scanned) {
        _schedulePoll();
      }
    });
  }

  Future<void> _pollOnce() async {
    final code = _code;
    final deadline = _deadline;
    if (code == null || deadline == null) return;
    final remaining = deadline.difference(DateTime.now()).inSeconds;
    if (remaining <= 0) {
      _poll?.cancel();
      _cancelRemote();
      if (mounted) {
        setState(() {
          _phase = _QrPhase.expired;
          _message = '二维码已过期，请重新获取。';
        });
      }
      return;
    }
    if (mounted) setState(() => _remainingSec = remaining);
    _QrPoll poll;
    try {
      poll = _QrPoll.fromJson(
        await _repository.authQrPoll(widget.source, code.token),
      );
    } catch (failure) {
      _poll?.cancel();
      if (mounted) {
        setState(() {
          _phase = _QrPhase.error;
          _message = '$failure';
        });
      }
      return;
    }
    if (!mounted) return;
    switch (poll.status) {
      case 'pending':
        break;
      case 'scanned':
        setState(() {
          _phase = _QrPhase.scanned;
          _message = poll.message;
        });
      case 'confirmed':
        _poll?.cancel();
        await _saveCookies(poll);
      case 'expired':
        _poll?.cancel();
        setState(() {
          _phase = _QrPhase.expired;
          _message = poll.message.isNotEmpty ? poll.message : '二维码已过期，请重新获取。';
        });
      case 'error':
        _poll?.cancel();
        setState(() {
          _phase = _QrPhase.error;
          _message = poll.message.isNotEmpty ? poll.message : '扫码登录失败，请重新获取二维码。';
        });
      default:
        _poll?.cancel();
        setState(() {
          _phase = _QrPhase.error;
          _message = '未知的扫码状态：${poll.status}';
        });
    }
  }

  /// confirmed 後保存 Cookie：沿用瀏覽器登入嗰條路——
  /// sourceAccount(source, 'setCookies', {'cookie': '名=值; ...'})，
  /// 寫入該模組 cookie store；同時附上原始 cookies 清單
  /// （含 domain/path），等模組有需要時自行取用。然後刷新模組
  /// 帳號狀態（sourceAccount ''），記低本機登入時間，帶狀態返回。
  Future<void> _saveCookies(_QrPoll poll) async {
    final pairs = <String>[];
    for (final cookie in poll.cookies) {
      final name = (cookie['name'] as String? ?? '').trim();
      if (name.isEmpty) continue;
      pairs.add('$name=${cookie['value'] ?? ''}');
    }
    if (pairs.isEmpty) {
      if (mounted) {
        setState(() {
          _phase = _QrPhase.error;
          _message = '登录成功，但未收到 Cookie，请重新获取二维码。';
        });
      }
      return;
    }
    if (mounted) setState(() => _phase = _QrPhase.saving);
    try {
      await _repository.sourceAccount(widget.source, 'setCookies', {
        'cookie': pairs.join('; '),
        'cookies': poll.cookies,
      });
      Map<String, dynamic> status;
      try {
        status = await _repository.sourceAccount(widget.source, '', {});
      } catch (_) {
        status = {
          'loggedIn': true,
          if (poll.accountName.isNotEmpty) 'name': poll.accountName,
        };
      }
      _saved = true;
      LibraryLogin.invalidate(widget.source);
      AppScope.of(context).store?.markLoginSaved(widget.source);
      if (mounted) Navigator.pop(context, status);
    } catch (failure) {
      if (mounted) {
        setState(() {
          _phase = _QrPhase.error;
          _message = '保存登录状态失败：$failure';
        });
      }
    }
  }

  void _close() {
    _poll?.cancel();
    _cancelRemote();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final site = SourceSite.byId(widget.source);
    final colors = Theme.of(context).colorScheme;
    final busy = _phase == _QrPhase.loading || _phase == _QrPhase.saving;
    return AlertDialog(
      title: Text(zh('扫码登录 ${site.displayName}')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (_phase == _QrPhase.loading || _phase == _QrPhase.saving)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_code != null &&
                (_phase == _QrPhase.ready || _phase == _QrPhase.scanned))
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    // 二維碼黑白對比唔跟主題：深色模式都要白底先掃到。
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Image.memory(
                    _code!.image,
                    width: 220,
                    height: 220,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        Text(zh('二维码图片无法显示，请重新获取。')),
                  ),
                ),
              ),
            Text(
              zh(_statusText()),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _phase == _QrPhase.error || _phase == _QrPhase.expired
                    ? colors.error
                    : _phase == _QrPhase.scanned
                    ? colors.primary
                    : null,
              ),
            ),
            if (_code != null &&
                _code!.hint.isNotEmpty &&
                (_phase == _QrPhase.ready || _phase == _QrPhase.scanned))
              Text(
                zhContent(_code!.hint),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            if (_phase == _QrPhase.ready || _phase == _QrPhase.scanned)
              Text(
                zh('二维码有效期还剩 $_remainingSec 秒'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : _close,
          child: Text(zh('取消')),
        ),
        if (_phase == _QrPhase.expired || _phase == _QrPhase.error)
          FilledButton(
            onPressed: _fetchQr,
            child: Text(zh('重新获取二维码')),
          ),
      ],
    );
  }

  String _statusText() {
    switch (_phase) {
      case _QrPhase.loading:
        return '正在获取二维码…';
      case _QrPhase.ready:
        return '请使用手机扫码登录';
      case _QrPhase.scanned:
        return _message.isNotEmpty ? _message : '已扫码，等待确认';
      case _QrPhase.expired:
        return _message.isNotEmpty ? _message : '二维码已过期，请重新获取。';
      case _QrPhase.error:
        return _message.isNotEmpty ? _message : '扫码登录失败，请重新获取二维码。';
      case _QrPhase.saving:
        return '登录成功，正在保存…';
    }
  }
}
