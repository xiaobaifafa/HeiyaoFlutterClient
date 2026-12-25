import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';

class CrispSupportPage extends StatefulWidget {
  const CrispSupportPage({super.key, required this.session});

  final SessionController session;

  @override
  State<CrispSupportPage> createState() => _CrispSupportPageState();
}

class _CrispSupportPageState extends State<CrispSupportPage> {
  static const _websiteId = '5f615e3b-0731-494f-8a46-78e766961511';

  WebviewController? _controller;
  StreamSubscription<LoadingState>? _loadingSubscription;
  bool _initialized = false;
  bool _openingBrowser = false;
  bool _sessionDataSent = false;
  String? _error;

  Uri get _chatUri =>
      Uri.https('go.crisp.chat', '/chat/embed/', <String, String>{
        'website_id': _websiteId,
        'locale': 'zh-cn',
        'user_email': widget.session.accountEmail,
        'user_nickname': _nickname,
        'token_id': widget.session.accountEmail,
      });

  String get _nickname {
    final nickname =
        widget.session.account['name'] ?? widget.session.account['nickname'];
    if (nickname != null && '$nickname'.trim().isNotEmpty) return '$nickname';
    final email = widget.session.accountEmail;
    return email.contains('@') ? email.split('@').first : '黑曜加速器用户';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_initializeOnDemand());
  }

  Future<void> _initializeOnDemand() async {
    if (!Platform.isWindows) {
      await _openInBrowser();
      return;
    }
    try {
      final runtime = await WebviewController.getWebViewVersion();
      if (!mounted) return;
      if (runtime == null) {
        await _openInBrowser();
        return;
      }

      final controller = WebviewController();
      _controller = controller;
      await controller.initialize();
      if (!mounted) return;
      _loadingSubscription = controller.loadingState.listen((state) {
        if (state == LoadingState.navigationCompleted) {
          unawaited(_sendSessionData());
        }
      });
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      setState(() => _initialized = true);
      await controller.loadUrl(_chatUri.toString());
    } catch (_) {
      if (!mounted) return;
      setState(() => _initialized = false);
      await _releaseController();
      if (!mounted) return;
      await _openInBrowser();
    }
  }

  Future<void> _sendSessionData() async {
    final controller = _controller;
    if (controller == null || _sessionDataSent || !mounted) return;
    _sessionDataSent = true;
    final account = widget.session.account;
    final plan = account['plan'];
    final planName = plan is Map
        ? '${plan['name'] ?? account['plan_name'] ?? '暂无有效套餐'}'
        : '${account['plan_name'] ?? '暂无有效套餐'}';
    final expiredAt = '${account['expired_at'] ?? account['expire_at'] ?? ''}';
    final script =
        'window.\$crisp = window.\$crisp || []; '
        'window.\$crisp.push(["set", "session:data", '
        '[[["plan", ${jsonEncode(planName)}], '
        '["expired_at", ${jsonEncode(expiredAt)}], '
        '["client", "Windows"]]]]);';
    try {
      await controller.executeScript(script);
    } catch (_) {
      // The chat stays usable if Crisp has not exposed its queue yet.
    }
  }

  Future<void> _openInBrowser() async {
    if (_openingBrowser) return;
    _openingBrowser = true;
    try {
      final opened = await launchUrl(
        _chatUri,
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      if (opened) {
        unawaited(Navigator.of(context).maybePop());
      } else {
        setState(() => _error = '无法打开系统浏览器，请检查默认浏览器设置。');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开系统浏览器，请检查默认浏览器设置。');
    } finally {
      _openingBrowser = false;
    }
  }

  @override
  void dispose() {
    unawaited(_releaseController());
    super.dispose();
  }

  Future<void> _releaseController() async {
    final subscription = _loadingSubscription;
    _loadingSubscription = null;
    final controller = _controller;
    _controller = null;
    final disposal = controller?.dispose();
    if (subscription != null) await subscription.cancel();
    if (disposal != null) await disposal;
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '在线客服',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
            ),
            if (_error != null)
              TextButton.icon(
                onPressed: _openInBrowser,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('在浏览器打开'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Container(
              color: Colors.white,
              child: _initialized && _controller != null
                  ? Webview(_controller!)
                  : Center(
                      child: _error == null
                          ? const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox.square(
                                  dimension: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                SizedBox(height: 12),
                                Text(
                                  '正在连接客服…',
                                  style: TextStyle(
                                    color: HeiyaoColors.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              _error!,
                              style: const TextStyle(color: HeiyaoColors.muted),
                            ),
                    ),
            ),
          ),
        ),
      ],
    ),
  );
}
