import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api/user_error.dart';
import '../../core/session/node_latency.dart';
import '../../core/session/session_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/press_scale.dart';
import '../widgets/surface_card.dart';
import '../widgets/toast.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({
    super.key,
    required this.session,
    required this.onNotices,
  });

  final SessionController session;
  final VoidCallback onNotices;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.session.connected) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 620;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 850),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              compact ? 16 : 34,
              8,
              compact ? 16 : 34,
              26,
            ),
            child: Column(
              children: [
                _announcement(),
                const SizedBox(height: 17),
                _nodeControl(compact),
                const SizedBox(height: 14),
                _connectPanel(compact),
                const SizedBox(height: 12),
                _trafficPanel(compact),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _announcement() {
    final first = widget.session.notices.isEmpty
        ? null
        : widget.session.notices.first;
    final title = first != null
        ? (first.title.isNotEmpty ? first.title : first.content)
        : '线路稳定运行中，黑曜加速器为你守护连接';
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
      onTap: widget.onNotices,
      child: Row(
        children: [
          const Icon(
            Icons.campaign_outlined,
            color: HeiyaoColors.primary,
            size: 20,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '网络公告',
                  style: TextStyle(color: HeiyaoColors.muted, fontSize: 10),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          PressScale(
            child: IconButton(
              onPressed: widget.onNotices,
              icon: const Icon(
                Icons.chevron_right_rounded,
                color: HeiyaoColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nodeControl(bool compact) => Row(
    children: [
      Expanded(
        child: SurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          onTap: _showNodes,
          child: Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                color: HeiyaoColors.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _selectedName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _nodeSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: HeiyaoColors.muted,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _latencyBadge(_latencyForSelected),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: HeiyaoColors.primary,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 10),
      SizedBox.square(
        dimension: 48,
        child: PressScale(
          enabled: !widget.session.connecting,
          child: Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: HeiyaoColors.border),
            ),
            child: IconButton(
              tooltip: '刷新节点并测速',
              onPressed: widget.session.connecting ? null : _refreshNodes,
              icon: const Icon(
                Icons.refresh_rounded,
                color: HeiyaoColors.primary,
              ),
            ),
          ),
        ),
      ),
    ],
  );

  String get _selectedName {
    final group = _selectedGroup;
    return group == null ? '自动选择线路' : '${group['name'] ?? '线路'}';
  }

  String get _selectedProtocol {
    final group = _selectedGroup;
    if (group == null) {
      return widget.session.groups.isEmpty
          ? '当前暂无有效套餐/可用线路'
          : '${widget.session.groups.length} 条可用线路';
    }
    return _protocolOf(group);
  }

  String get _nodeSubtitle {
    final count = widget.session.groups.length;
    if (count == 0) return '当前暂无有效套餐/可用线路';
    final group = _selectedGroup;
    if (group == null) return '$count 条可用线路';
    return '$count 条线路 · $_selectedProtocol';
  }

  dynamic get _selectedGroup {
    for (final group in widget.session.groups) {
      if ('${group['id']}' == widget.session.selectedGroupId) return group;
    }
    return null;
  }

  Widget _connectPanel(bool compact) => SurfaceCard(
    padding: EdgeInsets.fromLTRB(compact ? 12 : 23, 16, compact ? 12 : 23, 17),
    child: Column(
      children: [
        SizedBox(
          height: compact ? 224 : 250,
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [_ConnectionOrb(session: widget.session)],
            ),
          ),
        ),
        _statusCard(compact),
        const SizedBox(height: 11),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.shield_outlined,
              size: 15,
              color: widget.session.tunEnabled
                  ? HeiyaoColors.success
                  : HeiyaoColors.muted,
            ),
            const SizedBox(width: 6),
            Text(
              widget.session.tunEnabled ? 'TUN 全局接管已开启' : '系统代理模式',
              style: TextStyle(
                color: widget.session.tunEnabled
                    ? HeiyaoColors.success
                    : HeiyaoColors.muted,
                fontSize: 11,
              ),
            ),
            const SizedBox(width: 10),
            PressScale(
              child: TextButton.icon(
                onPressed: () async {
                  try {
                    await widget.session.setTunEnabled(
                      !widget.session.tunEnabled,
                    );
                  } catch (error) {
                    _showMessage(_message(error), isError: true);
                  }
                },
                icon: const Icon(Icons.settings_outlined, size: 15),
                label: Text(widget.session.tunEnabled ? '关闭 TUN' : '开启 TUN'),
                style: TextButton.styleFrom(
                  foregroundColor: HeiyaoColors.primary,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _statusCard(bool compact) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: HeiyaoColors.background,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.circle,
                    size: 7,
                    color: widget.session.connected
                        ? HeiyaoColors.success
                        : widget.session.connecting
                        ? HeiyaoColors.warning
                        : HeiyaoColors.muted,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    widget.session.connected
                        ? '已连接'
                        : widget.session.connecting
                        ? '连接中'
                        : '未连接',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Container(width: 1, height: 24, color: HeiyaoColors.border),
            Expanded(
              child: compact
                  ? _modePicker()
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _modeChoice('规则模式', false),
                        const SizedBox(width: 6),
                        _modeChoice('全局模式', true),
                      ],
                    ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          widget.session.connected
              ? '在线时长  ${_duration(widget.session.connectedDuration)}${widget.session.stats.latencyMs == null ? '' : '  ·  ${widget.session.stats.latencyMs} ms'}'
              : widget.session.connecting
              ? '正在建立安全连接，请稍候'
              : '点击圆形按钮进行连接',
          style: const TextStyle(
            color: HeiyaoColors.muted,
            fontSize: 11,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  Widget _modePicker() => PopupMenuButton<bool>(
    tooltip: '切换路由模式',
    initialValue: widget.session.globalMode,
    onSelected: (value) => _setMode(value),
    itemBuilder: (context) => const [
      PopupMenuItem(value: false, child: Text('规则模式')),
      PopupMenuItem(value: true, child: Text('全局模式')),
    ],
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          widget.session.globalMode ? '全局模式' : '规则模式',
          style: const TextStyle(
            color: HeiyaoColors.primary,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Icon(
          Icons.expand_more_rounded,
          color: HeiyaoColors.primary,
          size: 17,
        ),
      ],
    ),
  );

  Widget _modeChoice(String label, bool globalMode) => PressScale(
    child: InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => _setMode(globalMode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: widget.session.globalMode == globalMode
              ? Colors.white
              : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          boxShadow: widget.session.globalMode == globalMode
              ? [
                  const BoxShadow(
                    color: Color(0x10000000),
                    blurRadius: 5,
                    offset: Offset(0, 1),
                  ),
                ]
              : const [],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: widget.session.globalMode == globalMode
                ? HeiyaoColors.primary
                : HeiyaoColors.muted,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  Future<void> _setMode(bool value) async {
    try {
      await widget.session.setGlobalMode(value);
    } catch (error) {
      _showMessage(_message(error), isError: true);
    }
  }

  Widget _trafficPanel(bool compact) => SurfaceCard(
    padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 22, vertical: 15),
    child: Row(
      children: [
        Expanded(
          child: _trafficItem(
            Icons.arrow_upward_rounded,
            '上传',
            widget.session.stats.upBytes,
            widget.session.stats.upTotalBytes,
          ),
        ),
        Container(width: 1, height: 39, color: HeiyaoColors.border),
        Expanded(
          child: _trafficItem(
            Icons.arrow_downward_rounded,
            '下载',
            widget.session.stats.downBytes,
            widget.session.stats.downTotalBytes,
          ),
        ),
        if (!compact) ...[
          const SizedBox(width: 14),
          Icon(
            Icons.show_chart_rounded,
            color: HeiyaoColors.success.withValues(alpha: .8),
            size: 31,
          ),
        ],
      ],
    ),
  );

  Widget _trafficItem(IconData icon, String label, int rate, int total) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Container(
        width: 35,
        height: 35,
        decoration: const BoxDecoration(
          color: HeiyaoColors.primarySoft,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: HeiyaoColors.primary),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${formatBytes(rate)}/s',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              '$label  ·  ${formatBytes(total)}',
              style: const TextStyle(
                color: HeiyaoColors.muted,
                fontSize: 10,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Future<void> _refreshNodes() async {
    try {
      await widget.session.refreshNodes();
      _showMessage('节点列表已更新');
    } catch (_) {
      _showMessage('刷新失败，已保留当前线路', isError: true);
    }
  }

  Future<void> _showNodes() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500, maxHeight: 580),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(19, 17, 19, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '选择线路',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    PressScale(
                      child: IconButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (widget.session.groups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '当前暂无有效套餐/可用线路',
                      style: TextStyle(color: HeiyaoColors.muted),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: widget.session.groups.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final group = widget.session.groups[index];
                        final selected =
                            '${group['id']}' == widget.session.selectedGroupId;
                        final protocol = _protocolOf(group);
                        final delay = selected
                            ? _latencyForSelected
                            : _latencyOf(group);
                        return SurfaceCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 11,
                          ),
                          onTap: () {
                            widget.session.selectGroup(group);
                            Navigator.pop(dialogContext);
                          },
                          child: Row(
                            children: [
                              const Icon(
                                Icons.public_rounded,
                                color: HeiyaoColors.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${group['name'] ?? '线路'}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      protocol,
                                      style: const TextStyle(
                                        color: HeiyaoColors.muted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _latencyBadge(delay),
                              if (selected) ...[
                                const SizedBox(width: 8),
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: HeiyaoColors.primary,
                                  size: 19,
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _protocolOf(dynamic group) {
    final protocol = '${group['protocol'] ?? ''}'.trim();
    if (protocol.isNotEmpty) return protocol;
    final outbound = group['outbound'];
    if (outbound is Map && '${outbound['type'] ?? ''}'.isNotEmpty) {
      final type = '${outbound['type']}';
      return type == 'hysteria2' ? 'Hysteria2' : type.toUpperCase();
    }
    final tags = group['tags'];
    if (tags is List && tags.isNotEmpty) {
      return tags.map((tag) => tag.toString()).join(' · ');
    }
    return '${group['protocol'] ?? '未知协议'}';
  }

  NodeLatency get _latencyForSelected {
    final group = _selectedGroup;
    if (group == null) return const NodeLatency.untested();
    if (widget.session.connected) {
      final connectedLatency = widget.session.stats.latencyMs;
      if (connectedLatency != null) {
        return connectedLatency > 0
            ? NodeLatency.ok(connectedLatency)
            : const NodeLatency.timeout();
      }
    }
    return _latencyOf(group);
  }

  NodeLatency _latencyOf(dynamic group) {
    final id = '${group['id'] ?? ''}';
    final previous = widget.session.nodeLatencies[id];
    if (previous != null && previous.status != NodeLatencyStatus.untested) {
      return previous;
    }
    final raw = group['delay'] ?? group['ping'] ?? group['rtt'];
    final parsed = raw is num ? raw.toInt() : int.tryParse('$raw');
    if (parsed != null) {
      return parsed > 0 ? NodeLatency.ok(parsed) : const NodeLatency.timeout();
    }
    return previous ?? const NodeLatency.untested();
  }

  Widget _latencyBadge(NodeLatency latency) {
    final status = latency.status;
    final value = latency.milliseconds ?? 0;
    final color = switch (status) {
      NodeLatencyStatus.untested => HeiyaoColors.muted,
      NodeLatencyStatus.testing => HeiyaoColors.primary,
      NodeLatencyStatus.timeout => HeiyaoColors.danger,
      NodeLatencyStatus.ok =>
        value < 150
            ? HeiyaoColors.success
            : value <= 350
            ? HeiyaoColors.warning
            : HeiyaoColors.danger,
    };
    final label = switch (status) {
      NodeLatencyStatus.untested => '未测速',
      NodeLatencyStatus.testing => '测速中…',
      NodeLatencyStatus.timeout => '超时',
      NodeLatencyStatus.ok => '$value ms',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (status == NodeLatencyStatus.testing) ...[
            SizedBox.square(
              dimension: 9,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: color),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  String _duration(Duration duration) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  String _message(Object error) => userFacingError(error);

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    showHeiyaoToast(context, message, isError: isError);
  }
}

class _ConnectionOrb extends StatefulWidget {
  const _ConnectionOrb({required this.session});

  final SessionController session;

  @override
  State<_ConnectionOrb> createState() => _ConnectionOrbState();
}

class _ConnectionOrbState extends State<_ConnectionOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didUpdateWidget(covariant _ConnectionOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  void _syncAnimation() {
    if (widget.session.connected || widget.session.connecting) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.session.connected;
    final connecting = widget.session.connecting;
    final activeColor = connected ? HeiyaoColors.primary : HeiyaoColors.muted;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final glow = connected || connecting ? .08 + _pulse.value * .11 : .04;
        final scale = (connected || connecting ? 1 + _pulse.value * .035 : 1)
            .toDouble();
        return Transform.scale(
          scale: scale,
          child: PressScale(
            enabled: !connecting,
            child: GestureDetector(
              onTap: connecting
                  ? null
                  : () async {
                      try {
                        await widget.session.toggleConnection();
                      } catch (error) {
                        if (context.mounted) {
                          showHeiyaoToast(
                            context,
                            userFacingError(error),
                            isError: true,
                          );
                        }
                      }
                    },
              child: SizedBox(
                width: 184,
                height: 184,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    for (final size in [180.0, 151.0, 122.0])
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              activeColor.withValues(alpha: glow * .7),
                              activeColor.withValues(alpha: glow * .35),
                              activeColor.withValues(alpha: .008),
                            ],
                          ),
                          border: Border.all(
                            color: activeColor.withValues(alpha: glow * .35),
                          ),
                        ),
                      ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      width: 110,
                      height: 110,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: connected
                            ? HeiyaoColors.primary
                            : const Color(0xFFE9EDF3),
                        boxShadow: [
                          BoxShadow(
                            color: activeColor.withValues(
                              alpha: connected ? .28 : .09,
                            ),
                            blurRadius: connected ? 25 : 15,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (connecting)
                            SizedBox.square(
                              dimension: 31,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: HeiyaoColors.primary,
                                backgroundColor: HeiyaoColors.primary
                                    .withValues(alpha: .1),
                              ),
                            )
                          else
                            Icon(
                              Icons.power_settings_new_rounded,
                              size: 35,
                              color: connected
                                  ? Colors.white
                                  : HeiyaoColors.text,
                            ),
                          const SizedBox(height: 4),
                          Text(
                            connecting
                                ? '连接中'
                                : connected
                                ? '已连接'
                                : '点击连接',
                            style: TextStyle(
                              color: connected
                                  ? Colors.white
                                  : HeiyaoColors.muted,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
