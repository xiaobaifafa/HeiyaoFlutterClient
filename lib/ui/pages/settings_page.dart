import 'package:material_ui/material_ui.dart';

import '../../core/api/user_error.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/action_list.dart';
import '../widgets/press_scale.dart';
import '../widgets/toast.dart';
import '../widgets/surface_card.dart';
import 'feature_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.session, required this.onLogs});

  final SessionController session;
  final VoidCallback onLogs;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 850),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageTitle(title: '设置', subtitle: '根据使用习惯调整客户端体验'),
            ActionList(
              entries: [
                ActionEntry(
                  icon: Icons.rule_folder_outlined,
                  title: '自定义规则',
                  subtitle: '未启用 · 0 条规则',
                  color: const Color(0xFFE58B52),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FeaturePage(title: '自定义规则'),
                    ),
                  ),
                ),
                ActionEntry(
                  icon: Icons.settings_outlined,
                  title: '偏好设置',
                  subtitle: '主题 · 缩放 · 多国语言',
                  color: HeiyaoColors.primary,
                  onTap: () => _preferencesDialog(context),
                ),
              ],
            ),
            const SizedBox(height: 15),
            SurfaceCard(
              padding: const EdgeInsets.fromLTRB(17, 15, 17, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        color: HeiyaoColors.primary,
                        size: 19,
                      ),
                      SizedBox(width: 8),
                      Text(
                        '代理配置',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _settingRow(
                    icon: Icons.router_outlined,
                    title: '本地代理端口',
                    subtitle:
                        'HTTP / SOCKS5 · 127.0.0.1:${session.engine.httpPort}',
                    trailing: const Icon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: HeiyaoColors.muted,
                    ),
                  ),
                  const Divider(height: 1),
                  _settingRow(
                    icon: Icons.wifi_tethering_rounded,
                    title: '允许局域网共享',
                    subtitle: session.allowLan
                        ? '已开启 · 当前网络内的设备可访问代理'
                        : '仅本机访问',
                    trailing: Switch.adaptive(
                      value: session.allowLan,
                      activeThumbColor: HeiyaoColors.primary,
                      onChanged: (value) =>
                          _change(context, () => session.setAllowLan(value)),
                    ),
                  ),
                  const Divider(height: 1),
                  _settingRow(
                    icon: Icons.shield_outlined,
                    title: 'TUN 全局接管',
                    subtitle: session.tunEnabled
                        ? '已开启 · 更改后会重启当前连接'
                        : '未开启 · 仅代理应用的系统流量',
                    trailing: Switch.adaptive(
                      value: session.tunEnabled,
                      activeThumbColor: HeiyaoColors.primary,
                      onChanged: (value) =>
                          _change(context, () => session.setTunEnabled(value)),
                    ),
                  ),
                  const Divider(height: 1),
                  _settingRow(
                    icon: Icons.alt_route_rounded,
                    title: '路由模式',
                    subtitle: session.globalMode
                        ? '全局模式 · 所有目标交由代理'
                        : '规则模式 · 私有地址直连',
                    trailing: _RouteSelector(session: session),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 15),
            SurfaceCard(
              padding: const EdgeInsets.fromLTRB(17, 15, 17, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.swap_horiz_rounded,
                        color: Color(0xFFDC6474),
                        size: 19,
                      ),
                      SizedBox(width: 8),
                      Text(
                        '故障转移',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  _settingRow(
                    icon: Icons.autorenew_rounded,
                    title: '节点异常自动切换',
                    subtitle: session.failoverEnabled ? '已启用偏好设置' : '已关闭',
                    trailing: Switch.adaptive(
                      value: session.failoverEnabled,
                      activeThumbColor: HeiyaoColors.success,
                      onChanged: session.setFailoverEnabled,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 15),
            ActionList(
              entries: [
                ActionEntry(
                  icon: Icons.article_outlined,
                  title: '运行诊断',
                  subtitle: '查看 sing-box 内核日志',
                  color: const Color(0xFFDC6474),
                  onTap: onLogs,
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _settingRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget trailing,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      children: [
        Container(
          width: 31,
          height: 31,
          decoration: const BoxDecoration(
            color: HeiyaoColors.background,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 16, color: HeiyaoColors.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(color: HeiyaoColors.muted, fontSize: 10),
              ),
            ],
          ),
        ),
        trailing,
      ],
    ),
  );

  Future<void> _preferencesDialog(BuildContext context) async {
    var selectedScale = session.scale;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('偏好设置'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '主题',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                const Text(
                  '浅色商用主题',
                  style: TextStyle(color: HeiyaoColors.muted, fontSize: 12),
                ),
                const SizedBox(height: 18),
                const Text(
                  '界面缩放',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                Slider(
                  value: selectedScale,
                  min: .9,
                  max: 1.15,
                  divisions: 5,
                  label: '${(selectedScale * 100).round()}%',
                  onChanged: (value) {
                    setDialogState(() => selectedScale = value);
                    session.setScale(value);
                  },
                ),
                const SizedBox(height: 8),
                const Text(
                  '语言',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 7),
                DropdownButtonFormField<String>(
                  initialValue: session.language,
                  decoration: const InputDecoration(isDense: true),
                  items: const [
                    DropdownMenuItem(value: '简体中文', child: Text('简体中文')),
                    DropdownMenuItem(value: 'English', child: Text('English')),
                  ],
                  onChanged: (value) {
                    if (value != null) session.setLanguage(value);
                  },
                ),
              ],
            ),
          ),
          actions: [
            PressScale(
              child: TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('完成'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _change(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (error) {
      if (!context.mounted) return;
      showHeiyaoToast(context, userFacingError(error), isError: true);
    }
  }
}

class _RouteSelector extends StatelessWidget {
  const _RouteSelector({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) => SegmentedButton<bool>(
    segments: const [
      ButtonSegment(
        value: false,
        label: Text('规则', style: TextStyle(fontSize: 10)),
      ),
      ButtonSegment(
        value: true,
        label: Text('全局', style: TextStyle(fontSize: 10)),
      ),
    ],
    selected: {session.globalMode},
    showSelectedIcon: false,
    onSelectionChanged: (selection) {
      if (selection.isNotEmpty) {
        session.setGlobalMode(selection.first).catchError((error) {
          if (!context.mounted) return;
          showHeiyaoToast(context, userFacingError(error), isError: true);
        });
      }
    },
    style: ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 6),
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : HeiyaoColors.muted,
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? HeiyaoColors.primary
            : Colors.white,
      ),
    ),
  );
}
