import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/session/session_controller.dart';
import '../core/vpn/vpn_engine.dart';
import 'pages/account_page.dart';
import 'pages/auth_page.dart';
import 'pages/connect_page.dart';
import 'pages/more_page.dart';
import 'pages/settings_page.dart';
import 'theme/app_theme.dart';
import 'widgets/app_shell.dart';
import 'widgets/heiyao_logo.dart';
import 'widgets/notice_dialog.dart';
import 'widgets/press_scale.dart';

final engineProvider = Provider<VpnEngine>(
  (ref) => Platform.isWindows ? WindowsVpnEngine() : NativeVpnEngine(),
);
final sessionProvider = ChangeNotifierProvider<SessionController>(
  (ref) => SessionController(ref.watch(engineProvider)),
);

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WindowListener, TrayListener {
  late final AppLifecycleListener _lifecycle;
  static const MethodChannel _trayChannel = MethodChannel('heiyao/tray_menu');
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final ValueNotifier<bool> _canGoBack = ValueNotifier<bool>(false);
  late final _RouteStackObserver _routeObserver;
  bool _isExiting = false;
  bool _lifecycleDisposed = false;

  @override
  void initState() {
    super.initState();
    _routeObserver = _RouteStackObserver((canPop) {
      if (mounted) _canGoBack.value = canPop;
    });
    unawaited(ref.read(sessionProvider).restore());
    if (Platform.isWindows) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      _trayChannel.setMethodCallHandler(_onNativeTrayCall);
      unawaited(windowManager.setPreventClose(true));
    }
    _lifecycle = AppLifecycleListener(
      onDetach: () {
        if (!_isExiting) unawaited(ref.read(engineProvider).stop());
      },
    );
  }

  @override
  void dispose() {
    _disposeLifecycleListener();
    if (Platform.isWindows && !_isExiting) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
      _trayChannel.setMethodCallHandler(null);
    }
    if (!_isExiting) unawaited(ref.read(engineProvider).stop());
    _canGoBack.dispose();
    super.dispose();
  }

  @override
  void onWindowClose() {
    unawaited(_exitApp());
  }

  @override
  void onTrayIconMouseDown() {
    if (_isExiting) return;
    unawaited(_toggleMainWindow());
  }

  @override
  void onTrayIconRightMouseDown() async {
    if (_isExiting) return;
    final session = ref.read(sessionProvider);
    var nodeName = '未选择线路';
    for (final group in session.groups) {
      if (group is Map && '${group['id']}' == session.selectedGroupId) {
        nodeName = '${group['name'] ?? '线路'}';
        break;
      }
    }
    try {
      await _trayChannel.invokeMethod<void>('showMenu', <String, Object>{
        'connected': session.connected,
        'connecting': session.connecting,
        'globalMode': session.globalMode,
        'nodeName': nodeName,
      });
    } catch (error) {
      debugPrint('显示托盘菜单失败：$error');
    }
  }

  Future<void> _toggleMainWindow() async {
    try {
      if (await windowManager.isVisible() &&
          !await windowManager.isMinimized()) {
        await windowManager.hide();
      } else {
        if (await windowManager.isMinimized()) {
          await windowManager.restore();
        }
        await windowManager.show();
        await windowManager.focus();
      }
    } catch (error) {
      debugPrint('切换主窗口显示状态失败：$error');
    }
  }

  Future<void> _onNativeTrayCall(MethodCall call) async {
    if (call.method != 'onMenuAction' || call.arguments is! String) return;
    await _onTrayAction(call.arguments as String);
  }

  Future<void> _onTrayAction(String action) async {
    if (_isExiting) return;
    if (action == 'show') {
      await windowManager.show();
      await windowManager.focus();
    } else if (action == 'toggle') {
      try {
        await ref.read(sessionProvider).toggleConnection();
      } catch (error) {
        debugPrint('托盘连接操作失败：$error');
      }
    } else if (action == 'mode') {
      final session = ref.read(sessionProvider);
      try {
        await session.setGlobalMode(!session.globalMode);
      } catch (error) {
        debugPrint('托盘路由模式切换失败：$error');
      }
    } else if (action == 'quit') {
      await _exitApp();
    }
  }

  Future<void> _exitApp() async {
    if (_isExiting) return;
    _isExiting = true;

    // Freeze session work, stop the core and restore the system proxy, then
    // cancel the UI polling timer before removing native listeners.
    try {
      await ref.read(sessionProvider).quiesce();
    } catch (error) {
      debugPrint('等待会话任务结束失败：$error');
    }
    try {
      await ref.read(engineProvider).stop();
    } catch (error) {
      debugPrint('退出时清理代理核心失败：$error');
    }
    try {
      await ref.read(sessionProvider).shutdown();
    } catch (error) {
      debugPrint('停止会话定时器失败：$error');
    }

    _disposeLifecycleListener();
    trayManager.removeListener(this);
    windowManager.removeListener(this);
    _trayChannel.setMethodCallHandler(null);

    try {
      await trayManager.destroy();
    } catch (error) {
      debugPrint('销毁系统托盘失败：$error');
    }

    try {
      await windowManager.hide();
    } catch (error) {
      debugPrint('隐藏主窗口失败：$error');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      await _trayChannel.invokeMethod<void>('forceExit');
    } catch (error) {
      debugPrint('原生退出调用失败：$error');
    }
  }

  void _disposeLifecycleListener() {
    if (_lifecycleDisposed) return;
    _lifecycleDisposed = true;
    _lifecycle.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    return MaterialApp(
      navigatorKey: _navigatorKey,
      navigatorObservers: [_routeObserver],
      title: '黑曜加速器',
      debugShowCheckedModeBanner: false,
      theme: buildHeiyaoTheme(),
      locale: session.language == 'English'
          ? const Locale('en')
          : const Locale('zh'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh'), Locale('en')],
      builder: (context, child) {
        final viewport = MediaQuery.sizeOf(context);
        return SizedBox(
          width: viewport.width,
          height: viewport.height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: _GlobalWindowFrame(
              session: session,
              navigatorKey: _navigatorKey,
              canGoBack: _canGoBack,
              onNoticeTap: _showNotices,
              child: child ?? const SizedBox.expand(),
            ),
          ),
        );
      },
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
      ),
      home: const _AuthGate(),
    );
  }

  void _showNotices() {
    final navigatorContext = _navigatorKey.currentState?.context;
    if (navigatorContext == null) return;
    showSystemNotices(navigatorContext, ref.read(sessionProvider));
  }
}

void showSystemNotices(BuildContext context, SessionController session) {
  showDialog<void>(
    context: context,
    builder: (_) => NoticeDialog(session: session),
  );
}

class _RouteStackObserver extends NavigatorObserver {
  _RouteStackObserver(this.onChanged);

  final ValueChanged<bool> onChanged;

  void _update() {
    scheduleMicrotask(() => onChanged(navigator?.canPop() ?? false));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _update();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _update();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _update();
}

class _GlobalWindowFrame extends StatefulWidget {
  const _GlobalWindowFrame({
    required this.session,
    required this.navigatorKey,
    required this.canGoBack,
    required this.onNoticeTap,
    required this.child,
  });

  final SessionController session;
  final GlobalKey<NavigatorState> navigatorKey;
  final ValueListenable<bool> canGoBack;
  final VoidCallback onNoticeTap;
  final Widget child;

  @override
  State<_GlobalWindowFrame> createState() => _GlobalWindowFrameState();
}

class _GlobalWindowFrameState extends State<_GlobalWindowFrame> {
  bool _isAlwaysOnTop = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) unawaited(_readAlwaysOnTop());
  }

  Future<void> _readAlwaysOnTop() async {
    try {
      final isOnTop = await windowManager.isAlwaysOnTop();
      if (mounted) setState(() => _isAlwaysOnTop = isOnTop);
    } catch (_) {
      // Keep the control available even if the platform query is unsupported.
    }
  }

  Future<void> _toggleAlwaysOnTop() async {
    final next = !_isAlwaysOnTop;
    try {
      await windowManager.setAlwaysOnTop(next);
      if (mounted) setState(() => _isAlwaysOnTop = next);
    } catch (_) {
      // Do not interrupt normal window controls on older Windows versions.
    }
  }

  @override
  Widget build(BuildContext context) {
    final bar = SizedBox(
      height: 40,
      child: Row(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: widget.canGoBack,
            builder: (context, canGoBack, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 10),
                if (canGoBack)
                  _TitleBarButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: '返回',
                    onPressed: () =>
                        widget.navigatorKey.currentState?.maybePop(),
                  ),
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: HeiyaoLogo(size: 22),
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 7),
                  child: Text(
                    '黑曜加速器',
                    style: TextStyle(
                      color: HeiyaoColors.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                const Text(
                  'HEIYONETWORK',
                  style: TextStyle(
                    color: HeiyaoColors.primary,
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          if (widget.session.authenticated) ...[
            Stack(
              clipBehavior: Clip.none,
              children: [
                _TitleBarButton(
                  icon: Icons.notifications_none_rounded,
                  tooltip: '系统公告',
                  color: HeiyaoColors.primary,
                  onPressed: widget.onNoticeTap,
                ),
                if (widget.session.hasUnreadNotice)
                  Positioned(
                    top: 5,
                    right: 5,
                    child: IgnorePointer(
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: HeiyaoColors.danger,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (Platform.isWindows) ...[
            _TitleBarButton(
              icon: _isAlwaysOnTop ? Icons.push_pin : Icons.push_pin_outlined,
              tooltip: _isAlwaysOnTop ? '取消置顶' : '窗口置顶',
              active: _isAlwaysOnTop,
              onPressed: _toggleAlwaysOnTop,
            ),
            _TitleBarButton(
              icon: Icons.remove_rounded,
              tooltip: '最小化',
              onPressed: windowManager.minimize,
            ),
            _TitleBarButton(
              icon: Icons.close_rounded,
              tooltip: '关闭到系统托盘',
              danger: true,
              onPressed: windowManager.hide,
            ),
          ],
          const SizedBox(width: 7),
        ],
      ),
    );
    return Column(
      children: [
        Platform.isWindows
            ? DragToMoveArea(
                child: Material(color: Colors.transparent, child: bar),
              )
            : Material(color: Colors.transparent, child: bar),
        Expanded(child: widget.child),
      ],
    );
  }
}

class _TitleBarButton extends StatefulWidget {
  const _TitleBarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = HeiyaoColors.muted,
    this.active = false,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color color;
  final bool active;
  final bool danger;

  @override
  State<_TitleBarButton> createState() => _TitleBarButtonState();
}

class _TitleBarButtonState extends State<_TitleBarButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final highlight = widget.danger && _hovered
        ? HeiyaoColors.danger
        : widget.active
        ? HeiyaoColors.primary
        : widget.color;
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 31,
          height: 29,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: widget.active
                ? HeiyaoColors.primarySoft
                : _hovered
                ? widget.danger
                      ? HeiyaoColors.danger.withValues(alpha: .1)
                      : HeiyaoColors.text.withValues(alpha: .06)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: widget.onPressed,
              child: Icon(widget.icon, size: 17, color: highlight),
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthGate extends ConsumerWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    if (session.loading) {
      return Scaffold(
        backgroundColor: HeiyaoColors.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: .92, end: 1),
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeOutCubic,
                builder: (context, scale, child) => Transform.scale(
                  scale: scale,
                  child: Opacity(
                    opacity: scale.clamp(0.0, 1.0).toDouble(),
                    child: child,
                  ),
                ),
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: HeiyaoColors.primary.withValues(alpha: .14),
                        blurRadius: 18,
                        offset: const Offset(0, 7),
                      ),
                    ],
                  ),
                  child: const HeiyaoLogo(size: 58),
                ),
              ),
              const SizedBox(height: 15),
              const Text(
                '黑曜加速器',
                style: TextStyle(
                  color: HeiyaoColors.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '正在校验登录状态',
                style: TextStyle(color: HeiyaoColors.muted, fontSize: 11),
              ),
              const SizedBox(height: 18),
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: HeiyaoColors.primary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(textScaler: TextScaler.linear(session.scale)),
      child: session.authenticated
          ? MainShell(session: session)
          : AuthPage(session: session),
    );
  }
}

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key, required this.session});

  final SessionController session;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.session.refreshNotices());
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final pages = [
      ConnectPage(
        session: session,
        onNotices: () => showSystemNotices(context, session),
      ),
      AccountPage(session: session),
      SettingsPage(session: session, onLogs: _showLogs),
      MorePage(session: session),
    ];
    return AppShell(
      selectedIndex: _selectedIndex,
      onSelected: (index) => setState(() => _selectedIndex = index),
      child: pages[_selectedIndex],
    );
  }

  Future<void> _showLogs() async {
    final lines = await ref.read(engineProvider).getLogs();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('内核诊断日志'),
        content: SizedBox(
          width: 660,
          child: SingleChildScrollView(
            child: SelectableText(lines.isEmpty ? '暂无内核日志。' : lines.join('\n')),
          ),
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ),
        ],
      ),
    );
  }
}
