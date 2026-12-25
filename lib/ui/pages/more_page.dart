import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/api/user_error.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/action_list.dart';
import '../widgets/heiyao_logo.dart';
import '../widgets/press_scale.dart';
import '../widgets/surface_card.dart';
import '../widgets/toast.dart';
import 'crisp_support_page.dart';
import 'feature_page.dart';

class MorePage extends StatelessWidget {
  const MorePage({super.key, required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 850),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageTitle(title: '更多'),
            const Padding(
              padding: EdgeInsets.only(bottom: 15),
              child: Text(
                '黑曜加速器 支持团队随时提供帮助',
                style: TextStyle(color: HeiyaoColors.muted, fontSize: 12),
              ),
            ),
            _supportButton(context),
            const SizedBox(height: 15),
            ActionList(
              entries: [
                ActionEntry(
                  icon: Icons.language_rounded,
                  title: '官网',
                  subtitle: 'lxiaohei.com',
                  color: const Color(0xFF1E9B8B),
                  onTap: () => _open(context, 'https://lxiaohei.com'),
                ),
                ActionEntry(
                  icon: Icons.menu_book_outlined,
                  title: '帮助中心',
                  subtitle: '使用指南与常见问题',
                  color: HeiyaoColors.mint,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FeaturePage(title: '帮助中心'),
                    ),
                  ),
                ),
                ActionEntry(
                  icon: Icons.info_outline_rounded,
                  title: '关于我们',
                  subtitle: '版本 1.0.0 · 检查更新',
                  color: const Color(0xFFDF6472),
                  onTap: () => _about(context),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _supportButton(BuildContext context) => SizedBox(
    height: 54,
    child: PressScale(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF34C98A), Color(0xFF0BA66F)],
          ),
          borderRadius: BorderRadius.circular(15),
          boxShadow: [
            BoxShadow(
              color: HeiyaoColors.success.withValues(alpha: .18),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CrispSupportPage(session: session),
              ),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  color: Colors.white,
                  size: 19,
                ),
                SizedBox(width: 8),
                Text(
                  '在线客服',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> _about(BuildContext context) async {
    final shouldCheck = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('关于黑曜加速器'),
        content: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HeiyaoLogo(size: 48),
            SizedBox(width: 12),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('黑曜加速器'),
                SizedBox(height: 6),
                Text(
                  '版本 1.0.0+1',
                  style: TextStyle(color: HeiyaoColors.muted, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('关闭'),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('检查更新'),
            ),
          ),
        ],
      ),
    );
    if (shouldCheck == true && context.mounted) {
      showHeiyaoToast(context, '已是最新版本');
    }
  }

  Future<void> _open(BuildContext context, String url) async {
    try {
      if (Platform.isWindows) {
        await Process.start('rundll32.exe', [
          'url.dll,FileProtocolHandler',
          url,
        ]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [url]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [url]);
      }
    } catch (error) {
      if (context.mounted) {
        showHeiyaoToast(
          context,
          '打开链接失败：${userFacingError(error)}',
          isError: true,
        );
      }
    }
  }
}
