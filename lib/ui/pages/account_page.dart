import 'package:material_ui/material_ui.dart';

import '../../core/api/user_error.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/action_list.dart';
import '../widgets/press_scale.dart';
import '../widgets/surface_card.dart';
import '../widgets/toast.dart';
import 'account_feature_page.dart';

class AccountPage extends StatelessWidget {
  const AccountPage({super.key, required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 850),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageTitle(
              title: '账号',
              action: PressScale(
                child: IconButton.filledTonal(
                  tooltip: '刷新账户信息',
                  onPressed: () async {
                    try {
                      await session.refreshAccount();
                    } catch (error) {
                      if (!context.mounted) return;
                      _show(context, _message(error), isError: true);
                    }
                  },
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: HeiyaoColors.primary,
                  ),
                ),
              ),
            ),
            _membershipCard(),
            const SizedBox(height: 8),
            ActionList(
              compact: true,
              entries: [
                _entry(
                  context,
                  Icons.shopping_bag_outlined,
                  '在线商店',
                  '套餐与续费',
                  const Color(0xFF39A9D8),
                ),
                _entry(
                  context,
                  Icons.account_balance_wallet_outlined,
                  '我的钱包',
                  '余额与充值记录',
                  const Color(0xFFDB72A0),
                ),
                _entry(
                  context,
                  Icons.receipt_long_outlined,
                  '我的订单',
                  '订单与支付状态',
                  const Color(0xFFF0A52B),
                ),
                _entry(
                  context,
                  Icons.bar_chart_rounded,
                  '流量明细',
                  '查看使用记录',
                  HeiyaoColors.primary,
                ),
                _entry(
                  context,
                  Icons.people_alt_outlined,
                  '邀请返利',
                  '邀请好友获取奖励',
                  const Color(0xFF23B98B),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PressScale(
              child: SizedBox(
                height: 42,
                child: FilledButton.icon(
                  onPressed: () async {
                    final shouldLogout = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('退出登录？'),
                        content: const Text('退出后会断开当前代理连接并清除本机登录状态。'),
                        actions: [
                          PressScale(
                            child: TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: const Text('取消'),
                            ),
                          ),
                          PressScale(
                            child: FilledButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: const Text('退出登录'),
                            ),
                          ),
                        ],
                      ),
                    );
                    if (!context.mounted) return;
                    if (shouldLogout != true) return;
                    try {
                      await session.logout();
                    } catch (error) {
                      if (!context.mounted) return;
                      _show(context, _message(error), isError: true);
                    }
                  },
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text(
                    '登出',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFEF6570),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  ActionEntry _entry(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    Color color,
  ) => ActionEntry(
    icon: icon,
    title: title,
    subtitle: subtitle,
    color: color,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountFeaturePage(
          session: session,
          feature: switch (title) {
            '在线商店' => AccountFeature.shop,
            '我的钱包' => AccountFeature.wallet,
            '我的订单' => AccountFeature.orders,
            '流量明细' => AccountFeature.traffic,
            _ => AccountFeature.invite,
          },
        ),
      ),
    ),
  );

  Widget _membershipCard() {
    final total = _number(session.account['transfer_enable']);
    final used = _number(session.account['u']) + _number(session.account['d']);
    final progress = total <= 0 ? 0.0 : (used / total).clamp(0, 1).toDouble();
    final plan = session.account['plan'];
    final rawPlanName =
        (plan is Map ? plan['name'] : null) ?? session.account['plan_name'];
    final planName = rawPlanName?.toString().trim();
    final hasPlan = planName != null && planName.isNotEmpty;
    final email = session.account['email'] ?? session.accountEmail;
    final expired = _formatDate(
      session.account['expired_at'] ?? session.account['expire_at'],
    );
    final resetDays = _resetInDays(session.account);
    final balance = _number(session.account['balance']) / 100;
    final commission = _number(session.account['commission_balance']) / 100;
    return SurfaceCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 37,
                height: 37,
                decoration: const BoxDecoration(
                  color: HeiyaoColors.primarySoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.person_rounded,
                  color: HeiyaoColors.primary,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasPlan ? planName : '暂无有效套餐',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '账号：$email',
                      style: const TextStyle(
                        color: HeiyaoColors.muted,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '到期时间：$expired',
                      style: const TextStyle(
                        color: HeiyaoColors.muted,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '余额 ¥${balance.toStringAsFixed(2)} · 返利 ¥${commission.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: HeiyaoColors.muted,
                        fontSize: 11,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              StateBadge(label: hasPlan ? '激活' : '未订阅'),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text(
                  '套餐包流量',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                hasPlan
                    ? '已用 ${formatBytes(used)} / 总计 ${formatBytes(total)}'
                    : '暂无有效套餐',
                style: const TextStyle(
                  color: HeiyaoColors.muted,
                  fontSize: 10,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: const Color(0xFFEEF1F5),
              color: HeiyaoColors.primary,
            ),
          ),
          const SizedBox(height: 7),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF6E8),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                resetDays == null ? '流量重置周期以面板为准' : '流量将在 $resetDays 天后重置',
                style: const TextStyle(
                  color: Color(0xFFCF8722),
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  num _number(dynamic value) {
    if (value is num) return value;
    return num.tryParse('$value') ?? 0;
  }

  String _formatDate(dynamic value) {
    final numericValue = value is num ? value : num.tryParse('${value ?? ''}');
    if (value == null || value.toString().isEmpty || numericValue == 0) {
      return '长期有效';
    }
    DateTime? date;
    if (value is num) {
      final timestamp = value.toInt();
      date = DateTime.fromMillisecondsSinceEpoch(
        timestamp > 1000000000000 ? timestamp : timestamp * 1000,
      );
    } else {
      date = DateTime.tryParse(value.toString());
      final epoch = int.tryParse(value.toString());
      if (date == null && epoch != null) {
        date = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
      }
    }
    if (date == null) return value.toString();
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  int? _resetInDays(Map<String, dynamic> data) {
    final resetDay = data['reset_day'];
    final remainingDays = resetDay is num
        ? resetDay.toInt()
        : int.tryParse('${resetDay ?? ''}');
    if (remainingDays != null && remainingDays >= 0) return remainingDays;

    final resetAt = data['reset_at'] ?? data['transfer_reset_at'];
    if (resetAt != null) {
      final raw = resetAt is num ? resetAt.toInt() : int.tryParse('$resetAt');
      if (raw != null && raw > 0) {
        final date = DateTime.fromMillisecondsSinceEpoch(
          raw > 1000000000000 ? raw : raw * 1000,
        );
        return date.difference(DateTime.now()).inDays.clamp(0, 999).toInt();
      }
    }
    return null;
  }

  String _message(Object error) => userFacingError(error);

  void _show(BuildContext context, String message, {bool isError = false}) =>
      showHeiyaoToast(context, message, isError: isError);
}
