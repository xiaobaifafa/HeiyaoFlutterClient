import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'ui/heiyao_app.dart';
import 'ui/theme/app_theme.dart';

export 'ui/heiyao_app.dart' show App;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        title: '黑曜加速器',
        size: Size(920, 640),
        minimumSize: Size(920, 640),
        maximumSize: Size(920, 640),
        center: true,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
        backgroundColor: HeiyaoColors.background,
      ),
      () async {
        await windowManager.setAsFrameless();
        await windowManager.setResizable(false);
        await windowManager.setSize(const Size(920, 640));
        await windowManager.setMinimumSize(const Size(920, 640));
        await windowManager.setMaximumSize(const Size(920, 640));
        await windowManager.show();
        await windowManager.focus();
      },
    );
    final appDirectory = File(Platform.resolvedExecutable).parent.path;
    await trayManager.setIcon(
      '$appDirectory${Platform.pathSeparator}data${Platform.pathSeparator}'
      'flutter_assets${Platform.pathSeparator}assets${Platform.pathSeparator}heiyao.ico',
    );
    await trayManager.setToolTip('黑曜加速器');
  }
  runApp(const ProviderScope(child: App()));
}
