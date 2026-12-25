import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/panel_client.dart';
import '../../core/api/user_error.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';

class CheckoutDialog extends StatefulWidget {
  const CheckoutDialog({
    super.key,
    required this.session,
    required this.planName,
    required this.periodLabel,
    required this.priceFen,
    required this.onPaid,
    required this.onOpenOrders,
    this.planId,
    this.period,
    this.existingTradeNo,
    this.existingAmountFen,
  });

  final SessionController session;
  final String planName;
  final String periodLabel;
  final int priceFen;
  final Future<void> Function() onPaid;
  final VoidCallback onOpenOrders;
  final int? planId;
  final String? period;
  final String? existingTradeNo;
  final int? existingAmountFen;

  @override
  State<CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<CheckoutDialog> {
  final TextEditingController _couponController = TextEditingController();
  final FocusNode _couponFocus = FocusNode();
  List<Map<String, dynamic>> _methods = const [];
  int? _selectedMethodId;
  int _balanceFen = 0;
  int _couponDiscountFen = 0;
  String? _couponCode;
  String? _couponMessage;
  String? _errorMessage;
  String? _tradeNo;
  String? _checkoutData;
  int? _checkoutType;
  bool _loadingMethods = true;
  bool _checkingCoupon = false;
  bool _submitting = false;
  bool _showQr = false;
  bool _hasPendingOrder = false;
  bool _checkingStatus = false;
  bool _finished = false;
  Timer? _pollTimer;

  bool get _resumingOrder => widget.existingTradeNo != null;

  int get _baseAmountFen =>
      _resumingOrder ? (widget.existingAmountFen ?? 0) : widget.priceFen;

  int get _afterCouponFen =>
      math.max(0, _baseAmountFen - _couponDiscountFen).toInt();

  bool get _balanceCovers =>
      _afterCouponFen == 0 ||
      (!_resumingOrder && _balanceFen >= _afterCouponFen);

  int get _estimatedPayFen => _balanceCovers
      ? 0
      : (_resumingOrder
            ? _afterCouponFen
            : math.max(0, _afterCouponFen - _balanceFen).toInt());

  PanelClient? get _panel => widget.session.panel;

  @override
  void initState() {
    super.initState();
    _tradeNo = widget.existingTradeNo;
    _balanceFen = _resumingOrder
        ? 0
        : _number(widget.session.account['balance']);
    unawaited(_loadPaymentMethods());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _couponController.dispose();
    _couponFocus.dispose();
    super.dispose();
  }

  Future<void> _loadPaymentMethods() async {
    try {
      final methods = await _panel!.paymentMethods();
      if (!mounted) return;
      setState(() {
        _methods = methods;
        _selectedMethodId = methods.isEmpty ? null : _methodId(methods.first);
        _loadingMethods = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingMethods = false;
        _errorMessage = userFacingError(error);
      });
    }
  }

  Future<void> _checkCoupon() async {
    final code = _couponController.text.trim();
    if (code.isEmpty) {
      setState(() {
        _couponCode = null;
        _couponDiscountFen = 0;
        _couponMessage = '请输入优惠码';
      });
      return;
    }
    if (widget.planId == null || widget.period == null) return;
    setState(() {
      _checkingCoupon = true;
      _couponMessage = null;
      _errorMessage = null;
    });
    try {
      final coupon = await _panel!.checkCoupon(
        code: code,
        planId: widget.planId!,
        period: widget.period!,
      );
      final type = _number(coupon['type']);
      final value = _decimal(coupon['value']);
      var discount = 0;
      if (type == 1) {
        discount = value.round();
      } else if (type == 2) {
        discount = (_baseAmountFen * value / 100).round();
      }
      discount = discount.clamp(0, _baseAmountFen).toInt();
      if (!mounted) return;
      setState(() {
        _couponCode = code;
        _couponDiscountFen = discount;
        _couponMessage = discount > 0
            ? '优惠码已生效，立减 ¥${_yuan(discount)}'
            : '优惠码有效';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _couponCode = null;
        _couponDiscountFen = 0;
        _couponMessage = userFacingError(error);
      });
    } finally {
      if (mounted) setState(() => _checkingCoupon = false);
    }
  }

  Future<void> _submitOrder() async {
    if (_submitting || (_loadingMethods && !_balanceCovers)) return;
    if (!_balanceCovers && _selectedMethodId == null) {
      setState(() => _errorMessage = '请选择支付方式');
      return;
    }
    setState(() {
      _submitting = true;
      _errorMessage = null;
      _hasPendingOrder = false;
    });
    try {
      final tradeNo =
          _tradeNo ??
          await _panel!.saveOrder(
            planId: widget.planId!,
            period: widget.period!,
            couponCode: _couponCode ?? '',
          );
      if (!mounted) return;
      _tradeNo = tradeNo;
      final checkout = await _panel!.checkoutOrder(
        tradeNo: tradeNo,
        methodId: _balanceCovers ? 0 : _selectedMethodId!,
      );
      final type = _number(checkout['type']);
      final data = checkout['data'];
      if (!mounted) return;
      if (type == -1) {
        await _completePayment();
        return;
      }
      if ((type != 0 && type != 1) || data == null || '$data'.isEmpty) {
        throw const FormatException('支付渠道没有返回有效的收银台信息');
      }
      setState(() {
        _checkoutType = type;
        _checkoutData = '$data';
        _showQr = true;
        _errorMessage = null;
      });
      _startPolling();
    } catch (error) {
      if (!mounted) return;
      final message = userFacingError(error);
      final lower = message.toLowerCase();
      setState(() {
        _errorMessage = message;
        _hasPendingOrder =
            lower.contains('unpaid') ||
            lower.contains('pending order') ||
            message.contains('未付款') ||
            message.contains('未支付') ||
            message.contains('待支付') ||
            message.contains('待付款');
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_pollOrderStatus());
    });
  }

  Future<void> _pollOrderStatus() async {
    final tradeNo = _tradeNo;
    if (tradeNo == null || _checkingStatus || _finished) return;
    _checkingStatus = true;
    try {
      final status = await _panel!.orderStatus(tradeNo);
      if (!mounted) return;
      if (status == 1 || status == 3) {
        await _completePayment();
      } else if (status == 2) {
        _pollTimer?.cancel();
        setState(() => _errorMessage = '订单已取消');
      }
    } catch (_) {
      // Payment gateways can briefly delay order status propagation.
    } finally {
      _checkingStatus = false;
    }
  }

  Future<void> _completePayment() async {
    if (_finished) return;
    _finished = true;
    _pollTimer?.cancel();
    try {
      await widget.onPaid();
    } catch (_) {
      // The payment succeeded even if the account refresh is temporarily offline.
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _cancelCurrentOrder() async {
    final tradeNo = _tradeNo;
    if (tradeNo == null) return;
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    try {
      await _panel!.cancelOrder(tradeNo);
      if (mounted) Navigator.of(context).pop(false);
    } catch (error) {
      if (mounted) setState(() => _errorMessage = userFacingError(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openPaymentPage() async {
    final value = _checkoutData;
    if (value == null) return;
    try {
      final opened = await launchUrl(
        Uri.parse(value),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        setState(() => _errorMessage = '无法打开支付页面，请检查默认浏览器');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = '无法打开支付页面，请检查默认浏览器');
      }
    }
  }

  Future<void> _openOrders() async {
    Navigator.of(context).pop(false);
    widget.onOpenOrders();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    insetPadding: const EdgeInsets.all(24),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520, maxHeight: 690),
      child: _showQr ? _paymentContent() : _confirmContent(),
    ),
  );

  Widget _confirmContent() => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(24, 18, 24, 22),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dialogHeader(_resumingOrder ? '继续支付' : '确认订单'),
        const SizedBox(height: 17),
        _summaryCard(),
        if (!_resumingOrder) ...[const SizedBox(height: 15), _couponEntry()],
        const SizedBox(height: 16),
        _paymentMethodsSection(),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          _errorCard(),
        ],
        if (_hasPendingOrder) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _openOrders,
            icon: const Icon(Icons.receipt_long_rounded),
            label: const Text('前往我的订单继续支付'),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _submitting ? null : () => Navigator.pop(context),
                child: const Text('稍后处理'),
              ),
            ),
            if (_resumingOrder) ...[
              const SizedBox(width: 9),
              IconButton.filledTonal(
                tooltip: '取消订单',
                onPressed: _submitting ? null : _cancelCurrentOrder,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
            const SizedBox(width: 9),
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: _submitting || (_loadingMethods && !_balanceCovers)
                    ? null
                    : _submitOrder,
                child: _submitting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(_balanceCovers ? '确认余额支付' : '确认支付'),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _dialogHeader(String title) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 3),
            const Text(
              '黑曜加速器安全收银台',
              style: TextStyle(color: HeiyaoColors.muted, fontSize: 11),
            ),
          ],
        ),
      ),
      IconButton(
        tooltip: '关闭',
        onPressed: _submitting ? null : () => Navigator.pop(context),
        icon: const Icon(Icons.close_rounded, color: HeiyaoColors.muted),
      ),
    ],
  );

  Widget _summaryCard() => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: HeiyaoColors.background,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: HeiyaoColors.border),
    ),
    child: Column(
      children: [
        _summaryRow('套餐', widget.planName),
        const SizedBox(height: 8),
        _summaryRow('周期', widget.periodLabel),
        const SizedBox(height: 8),
        _summaryRow('原价', '¥${_yuan(_baseAmountFen)}'),
        if (_couponDiscountFen > 0) ...[
          const SizedBox(height: 8),
          _summaryRow(
            '优惠抵扣',
            '−¥${_yuan(_couponDiscountFen)}',
            valueColor: HeiyaoColors.success,
          ),
        ],
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 11),
          child: Divider(height: 1),
        ),
        _summaryRow(
          '预计支付',
          '¥${_yuan(_estimatedPayFen)}',
          valueColor: HeiyaoColors.primary,
          large: true,
        ),
      ],
    ),
  );

  Widget _summaryRow(
    String label,
    String value, {
    Color valueColor = HeiyaoColors.text,
    bool large = false,
  }) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: const TextStyle(color: HeiyaoColors.muted, fontSize: 12),
        ),
      ),
      Text(
        value,
        style: TextStyle(
          color: valueColor,
          fontSize: large ? 18 : 12,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );

  Widget _couponEntry() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('优惠码', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 7),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _couponController,
              focusNode: _couponFocus,
              enabled: !_submitting && !_checkingCoupon,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                hintText: '输入优惠码',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 12,
                ),
              ),
              onChanged: (_) {
                setState(() {
                  _couponCode = null;
                  _couponDiscountFen = 0;
                  _couponMessage = null;
                });
              },
              onSubmitted: (_) => _checkCoupon(),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: _checkingCoupon || _submitting ? null : _checkCoupon,
            child: _checkingCoupon
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('验证'),
          ),
        ],
      ),
      if (_couponMessage != null) ...[
        const SizedBox(height: 5),
        Text(
          _couponMessage!,
          style: TextStyle(
            color: _couponCode == null
                ? HeiyaoColors.muted
                : HeiyaoColors.success,
            fontSize: 11,
          ),
        ),
      ],
    ],
  );

  Widget _paymentMethodsSection() {
    if (_balanceCovers) {
      return Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: HeiyaoColors.success.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: HeiyaoColors.success.withValues(alpha: .2)),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.account_balance_wallet_rounded,
              color: HeiyaoColors.success,
              size: 19,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                '账户余额 ¥${_yuan(_balanceFen)}，将自动抵扣本次订单。',
                style: const TextStyle(
                  color: HeiyaoColors.success,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('支付方式', style: TextStyle(fontWeight: FontWeight.w700)),
        if (!_resumingOrder && _balanceFen > 0) ...[
          const SizedBox(height: 4),
          Text(
            '账户余额 ¥${_yuan(_balanceFen)} 将先抵扣，剩余部分通过所选渠道支付。',
            style: const TextStyle(color: HeiyaoColors.muted, fontSize: 11),
          ),
        ],
        const SizedBox(height: 7),
        if (_loadingMethods)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_methods.isEmpty)
          const Text(
            '当前没有可用的支付方式。',
            style: TextStyle(color: HeiyaoColors.muted, fontSize: 12),
          )
        else
          for (final method in _methods) _paymentMethodRow(method),
      ],
    );
  }

  Widget _paymentMethodRow(Map<String, dynamic> method) {
    final id = _methodId(method);
    final selected = id == _selectedMethodId;
    final fee = _handlingFeeFen(method);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? HeiyaoColors.primarySoft : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _selectedMethodId = id),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? HeiyaoColors.primary : HeiyaoColors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 21,
                  color: selected ? HeiyaoColors.primary : HeiyaoColors.muted,
                ),
                _paymentMethodIcon(method),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${method['name'] ?? '支付渠道'}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (fee > 0)
                  Text(
                    '手续费 ¥${_yuan(fee)}',
                    style: const TextStyle(
                      color: HeiyaoColors.muted,
                      fontSize: 10,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _paymentContent() => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dialogHeader('扫码完成支付'),
        const SizedBox(height: 13),
        Center(
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: HeiyaoColors.border),
              boxShadow: [
                BoxShadow(
                  color: HeiyaoColors.text.withValues(alpha: .05),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: QrImageView(
              data: _checkoutData ?? '',
              version: QrVersions.auto,
              size: 244,
              backgroundColor: Colors.white,
              errorCorrectionLevel: QrErrorCorrectLevel.H,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _checkoutType == 1 ? '使用手机扫码，或打开支付页面完成付款。' : '请使用对应支付应用扫描二维码。',
          textAlign: TextAlign.center,
          style: const TextStyle(color: HeiyaoColors.muted, fontSize: 12),
        ),
        if (_checkoutType == 1) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _openPaymentPage,
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: const Text('打开支付页'),
          ),
        ],
        const SizedBox(height: 12),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 1.8),
            ),
            SizedBox(width: 8),
            Text(
              '正在确认支付状态',
              style: TextStyle(color: HeiyaoColors.muted, fontSize: 11),
            ),
          ],
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 10),
          _errorCard(),
        ],
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('稍后回来查看订单'),
        ),
      ],
    ),
  );

  Widget _errorCard() => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: HeiyaoColors.danger.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Text(
      _errorMessage ?? '',
      style: const TextStyle(color: HeiyaoColors.danger, fontSize: 11),
    ),
  );

  int _methodId(Map<String, dynamic> method) => _number(method['id']);

  int _handlingFeeFen(Map<String, dynamic> method) {
    final fixed = _decimal(method['handling_fee_fixed']);
    final percent = _decimal(method['handling_fee_percent']);
    return fixed.round() + (_estimatedPayFen * percent / 100).round();
  }

  Widget _paymentMethodIcon(Map<String, dynamic> method) {
    final icon = '${method['icon'] ?? ''}'.trim();
    final uri = Uri.tryParse(icon);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: Image.network(
          icon,
          width: 23,
          height: 23,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => const Icon(
            Icons.account_balance_wallet_outlined,
            size: 20,
            color: HeiyaoColors.primary,
          ),
        ),
      );
    }
    return const Icon(
      Icons.account_balance_wallet_outlined,
      size: 20,
      color: HeiyaoColors.primary,
    );
  }

  int _number(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  num _decimal(dynamic value) {
    if (value is num) return value;
    return num.tryParse('${value ?? ''}') ?? 0;
  }

  String _yuan(int fen) => (fen / 100).toStringAsFixed(2);
}
