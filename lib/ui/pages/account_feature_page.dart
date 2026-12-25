import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/user_error.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/action_list.dart';
import '../widgets/press_scale.dart';
import '../widgets/surface_card.dart';
import '../widgets/toast.dart';
import '../widgets/checkout_dialog.dart';

enum AccountFeature { shop, wallet, orders, traffic, invite }

class AccountFeaturePage extends StatefulWidget {
  const AccountFeaturePage({
    super.key,
    required this.session,
    required this.feature,
  });

  final SessionController session;
  final AccountFeature feature;

  @override
  State<AccountFeaturePage> createState() => _AccountFeaturePageState();
}

class _AccountFeaturePageState extends State<AccountFeaturePage> {
  bool _loading = true;
  bool _generating = false;
  bool _transferring = false;
  Object? _error;
  dynamic _data;
  final Set<String> _cancellingTrades = <String>{};
  final TextEditingController _transferController = TextEditingController();

  String get _title => switch (widget.feature) {
    AccountFeature.shop => '在线商店',
    AccountFeature.wallet => '我的钱包',
    AccountFeature.orders => '我的订单',
    AccountFeature.traffic => '流量明细',
    AccountFeature.invite => '邀请返利',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _transferController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final panel = widget.session.panel;
      if (panel == null) {
        throw StateError('请先登录黑曜加速器账号');
      }
      _data = switch (widget.feature) {
        AccountFeature.shop => await panel.plans(),
        AccountFeature.wallet => await panel.userInfo(),
        AccountFeature.orders => await panel.orders(),
        AccountFeature.traffic => await panel.trafficLog(),
        AccountFeature.invite => await panel.inviteInfo(),
      };
    } catch (error) {
      _error = error;
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 11, 22, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _title,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            PressScale(
              child: IconButton(
                tooltip: '刷新',
                onPressed: _loading ? null : _load,
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: HeiyaoColors.primary,
                ),
              ),
            ),
            PressScale(
              child: IconButton(
                tooltip: '返回账号',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(
                  Icons.close_rounded,
                  color: HeiyaoColors.muted,
                ),
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          color: HeiyaoColors.primary,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
            children: [
              if (_error != null)
                _messageCard(userFacingError(_error!), retry: true)
              else if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 150),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                )
              else
                ..._content(),
            ],
          ),
        ),
      ),
    ],
  );

  List<Widget> _content() => switch (widget.feature) {
    AccountFeature.shop => _planCards(),
    AccountFeature.wallet => _walletContent(),
    AccountFeature.orders => _orderCards(),
    AccountFeature.traffic => _trafficCards(),
    AccountFeature.invite => _inviteCards(),
  };

  List<Widget> _planCards() {
    final plans = _data is List ? _data as List : const <dynamic>[];
    if (plans.isEmpty) {
      return [_messageCard('当前没有可购买的套餐。')];
    }
    return [
      for (final value in plans)
        if (value is Map)
          Padding(
            padding: const EdgeInsets.only(bottom: 13),
            child: _PlanPurchaseCard(
              plan: Map<String, dynamic>.from(value),
              onBuy: _showPlanCheckout,
            ),
          ),
    ];
  }

  Future<void> _showPlanCheckout(
    Map<String, dynamic> plan,
    String period,
    String periodLabel,
    int priceFen,
  ) async {
    final planId = _number(plan['id'])?.toInt();
    if (planId == null) {
      showHeiyaoToast(context, '套餐信息不完整，请刷新后重试', isError: true);
      return;
    }
    await _showCheckout(
      planName: '${plan['name'] ?? '流量套餐'}',
      periodLabel: periodLabel,
      priceFen: priceFen,
      planId: planId,
      period: period,
    );
  }

  Future<void> _showCheckout({
    required String planName,
    required String periodLabel,
    required int priceFen,
    int? planId,
    String? period,
    String? tradeNo,
  }) async {
    final paid = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CheckoutDialog(
        session: widget.session,
        planName: planName,
        periodLabel: periodLabel,
        priceFen: priceFen,
        planId: planId,
        period: period,
        existingTradeNo: tradeNo,
        existingAmountFen: tradeNo == null ? null : priceFen,
        onPaid: () async {
          try {
            await widget.session.refreshAccount();
          } catch (_) {
            // Payment confirmation is primary; the account can be refreshed again.
          }
        },
        onOpenOrders: _openOrdersFromCheckout,
      ),
    );
    if (!mounted) return;
    if (paid == true) {
      showHeiyaoToast(context, '支付成功，套餐已生效');
      if (widget.feature == AccountFeature.orders) await _load();
    } else if (widget.feature == AccountFeature.orders) {
      await _load();
    }
  }

  void _openOrdersFromCheckout() {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountFeaturePage(
          session: widget.session,
          feature: AccountFeature.orders,
        ),
      ),
    );
  }

  Future<void> _continueOrder(Map order) async {
    final plan = order['plan'];
    final planName = plan is Map
        ? '${plan['name'] ?? '流量套餐'}'
        : '${order['plan_name'] ?? '流量套餐'}';
    final tradeNo = '${order['trade_no'] ?? ''}';
    if (tradeNo.isEmpty) return;
    await _showCheckout(
      planName: planName,
      periodLabel: _period(order['period']),
      priceFen: (_number(order['total_amount']) ?? 0).toInt(),
      tradeNo: tradeNo,
    );
  }

  Future<void> _cancelOrder(String tradeNo) async {
    setState(() => _cancellingTrades.add(tradeNo));
    try {
      await widget.session.panel!.cancelOrder(tradeNo);
      if (!mounted) return;
      showHeiyaoToast(context, '订单已取消');
      await _load();
    } catch (error) {
      if (mounted) {
        showHeiyaoToast(context, userFacingError(error), isError: true);
      }
    } finally {
      if (mounted) setState(() => _cancellingTrades.remove(tradeNo));
    }
  }

  List<Widget> _walletContent() {
    final info = _data is Map ? _data as Map : const <String, dynamic>{};
    final balanceFen = (_number(info['balance']) ?? 0).round();
    final commissionFen = (_number(info['commission_balance']) ?? 0).round();
    return [
      LayoutBuilder(
        builder: (context, constraints) {
          final cards = [
            _walletBalanceCard(
              title: '消费余额',
              amountFen: balanceFen,
              icon: Icons.account_balance_wallet_outlined,
              color: HeiyaoColors.primary,
            ),
            _walletBalanceCard(
              title: '可用佣金',
              amountFen: commissionFen,
              icon: Icons.card_giftcard_rounded,
              color: HeiyaoColors.success,
            ),
          ];
          if (constraints.maxWidth < 520) {
            return Column(
              children: [cards[0], const SizedBox(height: 10), cards[1]],
            );
          }
          return Row(
            children: [
              Expanded(child: cards[0]),
              const SizedBox(width: 10),
              Expanded(child: cards[1]),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '佣金划转到余额',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 5),
            Text(
              '可用佣金 ¥${(commissionFen / 100).toStringAsFixed(2)}',
              style: const TextStyle(color: HeiyaoColors.muted, fontSize: 11),
            ),
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _transferController,
                    enabled: !_transferring && commissionFen > 0,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp(r'^\d*\.?\d{0,2}'),
                      ),
                    ],
                    decoration: const InputDecoration(
                      prefixText: '¥ ',
                      hintText: '输入划转金额',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _transferring || commissionFen <= 0
                      ? null
                      : () => setState(
                          () => _transferController.text = (commissionFen / 100)
                              .toStringAsFixed(2),
                        ),
                  child: const Text('全部划转'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: FilledButton(
                onPressed: _transferring || commissionFen <= 0
                    ? null
                    : () => _transferCommission(commissionFen),
                child: _transferring
                    ? const SizedBox.square(
                        dimension: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('确认划转'),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      ActionList(
        compact: true,
        entries: [
          ActionEntry(
            icon: Icons.shopping_bag_outlined,
            title: '购买订阅',
            subtitle: '查看客户端套餐与周期',
            color: const Color(0xFF39A9D8),
            onTap: () => _openFeature(AccountFeature.shop),
          ),
          ActionEntry(
            icon: Icons.people_alt_outlined,
            title: '邀请返利',
            subtitle: '查看邀请码与返利记录',
            color: HeiyaoColors.success,
            onTap: () => _openFeature(AccountFeature.invite),
          ),
        ],
      ),
    ];
  }

  Widget _walletBalanceCard({
    required String title,
    required int amountFen,
    required IconData icon,
    required Color color,
  }) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 7),
            Text(title, style: const TextStyle(color: HeiyaoColors.muted)),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          '¥${(amountFen / 100).toStringAsFixed(2)}',
          style: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  Future<void> _transferCommission(int commissionFen) async {
    final amount = num.tryParse(_transferController.text.trim());
    final amountFen = amount == null ? 0 : (amount * 100).round();
    if (amount == null || !amount.isFinite || amountFen <= 0) {
      showHeiyaoToast(context, '请输入大于 0 的划转金额', isError: true);
      return;
    }
    if (amountFen > commissionFen) {
      showHeiyaoToast(context, '划转金额不能超过可用佣金', isError: true);
      return;
    }
    setState(() => _transferring = true);
    try {
      await widget.session.panel!.transferToBalance(amountFen);
      final latest = await widget.session.refreshUserInfo();
      if (!mounted) return;
      _transferController.clear();
      setState(() => _data = latest);
      showHeiyaoToast(context, '佣金已划转到余额');
    } catch (error) {
      if (mounted) {
        showHeiyaoToast(context, userFacingError(error), isError: true);
      }
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  void _openFeature(AccountFeature feature) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AccountFeaturePage(session: widget.session, feature: feature),
      ),
    );
  }

  List<Widget> _orderCards() {
    final orders = _data is List ? _data as List : const <dynamic>[];
    if (orders.isEmpty) {
      return [_messageCard('暂无订单记录。')];
    }
    return [
      for (final value in orders)
        if (value is Map)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '订单 ${value['trade_no'] ?? value['order_no'] ?? '—'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      StateBadge(
                        label: _orderStatus(value['status']),
                        color: _orderColor(value['status']),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _dataRow(
                    '套餐',
                    _nestedName(value['plan']) ??
                        '${value['plan_name'] ?? '—'}',
                  ),
                  _dataRow('周期', _period(value['period'])),
                  _dataRow(
                    '金额',
                    '¥${((_number(value['total_amount']) ?? 0) / 100).toStringAsFixed(2)}',
                  ),
                  _dataRow('时间', _date(value['created_at'])),
                  if (_number(value['status']) == 0) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () => _continueOrder(value),
                            icon: const Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 16,
                            ),
                            label: const Text('继续支付'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed:
                                _cancellingTrades.contains(
                                  '${value['trade_no'] ?? ''}',
                                )
                                ? null
                                : () => _cancelOrder(
                                    '${value['trade_no'] ?? ''}',
                                  ),
                            icon:
                                _cancellingTrades.contains(
                                  '${value['trade_no'] ?? ''}',
                                )
                                ? const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.close_rounded, size: 16),
                            label: const Text('取消订单'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: HeiyaoColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
    ];
  }

  List<Widget> _trafficCards() {
    final logs = _data is List ? _data as List : const <dynamic>[];
    if (logs.isEmpty) {
      return [_messageCard('暂无流量明细。')];
    }
    return [
      for (final value in logs)
        if (value is Map)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _date(value['record_at']),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  _dataRow('上传', _bytes(value['u'])),
                  _dataRow('下载', _bytes(value['d'])),
                  _dataRow('倍率', '${value['server_rate'] ?? '1'}×'),
                  _dataRow(
                    '合计',
                    _bytes(
                      (_number(value['u']) ?? 0) + (_number(value['d']) ?? 0),
                    ),
                  ),
                ],
              ),
            ),
          ),
    ];
  }

  List<Widget> _inviteCards() {
    final info = _data is Map ? _data as Map : const <String, dynamic>{};
    final rawCodes = info['codes'];
    final codes = rawCodes is List ? rawCodes : const <dynamic>[];
    final stat = info['stat'];
    final stats = stat is List ? stat : const <dynamic>[];
    return [
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _dataRow('邀请人数', '${stats.isNotEmpty ? stats[0] : 0} 人'),
            _dataRow(
              '可用返利',
              '¥${((_number(stats.length > 4 ? stats[4] : null) ?? 0) / 100).toStringAsFixed(2)}',
            ),
            _dataRow(
              '待结算返利',
              '¥${((_number(stats.length > 2 ? stats[2] : null) ?? 0) / 100).toStringAsFixed(2)}',
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: FilledButton.icon(
                onPressed: _generating ? null : _generateCode,
                icon: _generating
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.add_rounded),
                label: const Text('生成邀请码'),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 13),
      if (codes.isEmpty)
        _messageCard('暂时没有邀请码，点击上方按钮生成。')
      else
        for (final value in codes)
          if (value is Map)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: _inviteCodeCard('${value['code'] ?? ''}', value),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: _inviteCodeCard('$value', const <String, dynamic>{}),
            ),
    ];
  }

  Widget _inviteCodeCard(String code, Map details) => SurfaceCard(
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                code,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '访问 ${details['pv'] ?? 0} 次 · ${_date(details['created_at'])}',
                style: const TextStyle(color: HeiyaoColors.muted, fontSize: 11),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '复制邀请链接',
          onPressed: code.isEmpty ? null : () => _copyInvite(code),
          icon: const Icon(Icons.copy_rounded, color: HeiyaoColors.primary),
        ),
      ],
    ),
  );

  Widget _messageCard(String message, {bool retry = false}) => SurfaceCard(
    child: Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: HeiyaoColors.muted),
          ),
        ),
        if (retry) TextButton(onPressed: _load, child: const Text('重试')),
      ],
    ),
  );

  Widget _dataRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: HeiyaoColors.muted)),
        ),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  Future<void> _generateCode() async {
    setState(() => _generating = true);
    try {
      await widget.session.panel!.generateInviteCode();
      if (!mounted) {
        return;
      }
      await _load();
      if (mounted) {
        showHeiyaoToast(context, '邀请码已生成');
      }
    } catch (error) {
      if (mounted) {
        showHeiyaoToast(context, userFacingError(error), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _generating = false);
      }
    }
  }

  Future<void> _copyInvite(String code) async {
    final link =
        'https://lxhei.top/#/register?code=${Uri.encodeComponent(code)}';
    try {
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) {
        showHeiyaoToast(context, '邀请链接已复制');
      }
    } catch (_) {
      if (mounted) {
        showHeiyaoToast(context, '复制失败，请稍后重试', isError: true);
      }
    }
  }

  num? _number(dynamic value) =>
      value is num ? value : num.tryParse('${value ?? ''}');

  String _bytes(dynamic value) {
    if (value is String && value.trim().isEmpty) {
      return '—';
    }
    return formatBytes(_number(value) ?? 0);
  }

  String? _nestedName(dynamic value) =>
      value is Map ? value['name']?.toString() : null;

  String _period(dynamic value) => switch ('$value') {
    'month_price' => '月付',
    'quarter_price' => '季付',
    'half_year_price' => '半年付',
    'year_price' => '年付',
    'two_year_price' => '两年付',
    'three_year_price' => '三年付',
    'onetime_price' => '一次性',
    'reset_price' => '重置流量',
    _ => '${value ?? '—'}',
  };

  String _orderStatus(dynamic value) => switch (_number(value)?.toInt()) {
    0 => '待支付',
    1 => '处理中',
    2 => '已取消',
    3 => '已完成',
    _ => '未知状态',
  };

  Color _orderColor(dynamic value) => switch (_number(value)?.toInt()) {
    0 => HeiyaoColors.warning,
    1 => HeiyaoColors.primary,
    2 => HeiyaoColors.muted,
    3 => HeiyaoColors.success,
    _ => HeiyaoColors.muted,
  };

  String _date(dynamic value) {
    if (value == null || '$value'.isEmpty || '$value' == '0') {
      return '—';
    }
    DateTime? date;
    if (value is num) {
      final timestamp = value.toInt();
      date = DateTime.fromMillisecondsSinceEpoch(
        timestamp > 1000000000000 ? timestamp : timestamp * 1000,
      );
    } else {
      date = DateTime.tryParse('$value');
    }
    if (date == null) {
      return '$value';
    }
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}

typedef _PlanBuyCallback = Future<void> Function(
  Map<String, dynamic> plan,
  String period,
  String periodLabel,
  int priceFen,
);

class _PlanPurchaseCard extends StatefulWidget {
  const _PlanPurchaseCard({required this.plan, required this.onBuy});

  final Map<String, dynamic> plan;
  final _PlanBuyCallback onBuy;

  @override
  State<_PlanPurchaseCard> createState() => _PlanPurchaseCardState();
}

class _PlanPurchaseCardState extends State<_PlanPurchaseCard> {
  static const Map<String, String> _periodLabels = <String, String>{
    'month_price': '月付',
    'quarter_price': '季付',
    'half_year_price': '半年付',
    'year_price': '年付',
    'two_year_price': '两年付',
    'three_year_price': '三年付',
    'onetime_price': '一次性',
    'reset_price': '重置流量',
  };

  late List<MapEntry<String, int>> _periods;
  String? _selectedPeriod;

  @override
  void initState() {
    super.initState();
    _readPeriods();
  }

  @override
  void didUpdateWidget(covariant _PlanPurchaseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.plan, widget.plan)) _readPeriods();
  }

  void _readPeriods() {
    _periods = <MapEntry<String, int>>[];
    for (final key in _periodLabels.keys) {
      final raw = widget.plan[key];
      final price = raw is num ? raw.round() : num.tryParse('$raw')?.round();
      if (price != null && price >= 0) {
        _periods.add(MapEntry(key, price));
      }
    }
    if (_selectedPeriod == null ||
        !_periods.any((period) => period.key == _selectedPeriod)) {
      _selectedPeriod = _periods.isEmpty ? null : _periods.first.key;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _periods.where((item) => item.key == _selectedPeriod);
    final current = selected.isEmpty ? null : selected.first;
    final rawGb = widget.plan['transfer_enable'];
    final quota = rawGb is num ? rawGb : num.tryParse('$rawGb') ?? 0;
    final quotaLabel =
        '${quota == quota.roundToDouble() ? quota.toInt() : quota} GB';
    final benefits = _benefits;

    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${widget.plan['name'] ?? '流量套餐'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              StateBadge(label: quotaLabel),
            ],
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              const Expanded(
                child: Text(
                  '套餐权益',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
              if (benefits.length > 4)
                TextButton(
                  onPressed: () => _showDetails(benefits),
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('详情', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 5),
          _benefitGrid(benefits.take(4).toList()),
          const SizedBox(height: 14),
          const Text(
            '选择订阅周期',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final period in _periods)
                _periodPill(
                  period.key,
                  _periodLabels[period.key]!,
                  period.key == _selectedPeriod,
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Text(
                  '套餐价格',
                  style: TextStyle(color: HeiyaoColors.muted, fontSize: 12),
                ),
              ),
              Text(
                current == null
                    ? '暂不可购买'
                    : '¥${(current.value / 100).toStringAsFixed(2)}',
                style: const TextStyle(
                  color: HeiyaoColors.primary,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: FilledButton(
              onPressed: current == null
                  ? null
                  : () => widget.onBuy(
                      widget.plan,
                      current.key,
                      _periodLabels[current.key]!,
                      current.value,
                    ),
              child: const Text('立即购买'),
            ),
          ),
        ],
      ),
    );
  }

  List<String> get _benefits {
    final parsed = _parseContent(widget.plan['content']);
    final speed = _number(widget.plan['speed_limit']);
    final devices = _number(widget.plan['device_limit']);
    final structured = <String>[
      speed == null || speed <= 0 ? '不限速' : '限速 ${_numberText(speed)}',
      devices == null || devices <= 0 ? '设备数不限' : '${_numberText(devices)} 台设备',
    ];
    final result = <String>[];
    for (final item in <String>[...structured, ...parsed]) {
      if (item.isEmpty || result.any((existing) => existing == item)) continue;
      result.add(item);
    }
    return result;
  }

  List<String> _parseContent(dynamic value) {
    var text = '$value';
    if (text.trim().isEmpty || text == 'null') return const <String>[];

    text = text
        .replaceAll(RegExp(r'<\s*br\b[^>]*>', caseSensitive: false), '\n')
        .replaceAll(
          RegExp(r'</\s*(?:p|li|div)\s*>', caseSensitive: false),
          '\n',
        )
        .replaceAll(
          RegExp(r'<\s*(?:p|li|div)\b[^>]*>', caseSensitive: false),
          '\n',
        )
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&#160;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    text = _removeEmoji(text);

    final entries = <String>[];
    for (var entry in text.split(RegExp(r'[\r\n|｜,，;；•·、。]+'))) {
      entry = entry
          .replaceAll(RegExp(r'^\s*(?:[-*▪▫◦]+|\d+[.)、])\s*'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (entry.isEmpty || entry.length > 48) continue;
      if (RegExp(
        r'^(适合人群|适用人群|推荐人群|推荐给|温馨提示|注意事项|特别说明|购买后|下单后|如有问题|请联系客服)\s*[:：]?',
      ).hasMatch(entry)) {
        continue;
      }
      entries.add(entry);
    }
    return entries;
  }

  String _removeEmoji(String value) => String.fromCharCodes(
    value.runes.where((rune) {
      final isEmojiBlock =
          (rune >= 0x1F000 && rune <= 0x1FAFF) ||
          (rune >= 0x2600 && rune <= 0x27BF) ||
          (rune >= 0xE0020 && rune <= 0xE007F) ||
          rune == 0x00A9 ||
          rune == 0x00AE ||
          rune == 0x2122;
      final isEmojiModifier = rune >= 0x1F3FB && rune <= 0x1F3FF;
      return !isEmojiBlock &&
          !isEmojiModifier &&
          rune != 0xFE0E &&
          rune != 0xFE0F &&
          rune != 0x200D;
    }),
  );

  num? _number(dynamic value) =>
      value is num ? value : num.tryParse('${value ?? ''}');

  String _numberText(num value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : '$value';

  Widget _benefitGrid(List<String> items) => Column(
    children: [
      for (var row = 0; row < 2; row++) ...[
        Row(
          children: [
            Expanded(child: _benefitCell(_itemAt(items, row * 2))),
            const SizedBox(width: 8),
            Expanded(child: _benefitCell(_itemAt(items, row * 2 + 1))),
          ],
        ),
        if (row == 0) const SizedBox(height: 5),
      ],
    ],
  );

  String _itemAt(List<String> items, int index) =>
      index < items.length ? items[index] : '';

  Widget _benefitCell(String text) => SizedBox(
    height: 18,
    child: text.isEmpty
        ? const SizedBox.expand()
        : Row(
            children: [
              const Icon(
                Icons.check_circle_outline_rounded,
                size: 14,
                color: HeiyaoColors.primary,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: HeiyaoColors.muted,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
  );

  void _showDetails(List<String> benefits) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400, maxHeight: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '套餐详情',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                for (final item in benefits)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.check_circle_outline_rounded,
                          size: 16,
                          color: HeiyaoColors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(item)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _periodPill(String period, String label, bool selected) => Material(
    color: selected ? HeiyaoColors.primary : HeiyaoColors.background,
    borderRadius: BorderRadius.circular(24),
    child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () => setState(() => _selectedPeriod = period),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: selected ? HeiyaoColors.primary : HeiyaoColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : HeiyaoColors.text,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}
