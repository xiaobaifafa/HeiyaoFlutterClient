import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class VpnStats {
  const VpnStats({
    this.upBytes = 0,
    this.downBytes = 0,
    this.upTotalBytes = 0,
    this.downTotalBytes = 0,
    this.latencyMs,
  });
  final int upBytes;
  final int downBytes;
  final int upTotalBytes;
  final int downTotalBytes;
  final int? latencyMs;
}

abstract class VpnEngine {
  bool get isRunning;
  bool get isProxyEnabled;
  int get httpPort;
  int get socksPort;
  Future<void> initialize();
  Future<void> prepare(
    String configJson, {
    String bypassHost = '',
    bool enableTun = false,
    bool globalMode = false,
    bool allowLan = false,
  });
  Future<void> activate();
  Future<void> pause();
  Future<void> start(
    String configJson, {
    String bypassHost = '',
    bool enableTun = false,
    bool globalMode = false,
    bool allowLan = false,
  });
  Future<void> toggle();
  Future<void> stop();
  Future<void> restart(String configJson);
  Future<VpnStats> getStats();
  Future<List<String>> getLogs();
}

class WindowsVpnEngine implements VpnEngine {
  static const MethodChannel _proxyChannel = MethodChannel(
    'heiyao/system_proxy',
  );
  Process? _process;
  final List<String> _logs = [];
  int _httpPort = 10808;
  int _socksPort = 10808;
  int _upRate = 0;
  int _downRate = 0;
  int _upTotal = 0;
  int _downTotal = 0;
  int _latency = -1;
  DateTime? _lastTrafficAt;
  StreamSubscription<String>? _trafficSubscription;
  HttpClient? _trafficClient;
  String _backupPath = '';
  bool _stopping = false;
  String? _lastConfig;
  String _lastBypassHost = '';
  bool _lastTunMode = false;
  bool _lastGlobalMode = false;
  bool _lastAllowLan = false;
  bool _initialized = false;
  bool _proxyEnabled = false;
  String? _preparedKey;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    await _restoreProxyIfNeeded();
    final exe = await _findCoreExecutable();
    if (exe == null) {
      _initialized = true;
      return;
    }
    final path = exe.path.replaceAll("'", "''");
    final script =
        r'''
Get-CimInstance Win32_Process -Filter "name='heiyao-core.exe'" |
  Where-Object { $_.ExecutablePath -eq 'PATH' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
'''
            .replaceAll('PATH', path);
    try {
      await _runPowerShell(script);
      _append('启动自检完成：已清理同目录残留内核');
    } catch (error) {
      _append('启动自检未能枚举旧内核：$error');
    } finally {
      _initialized = true;
    }
  }

  @override
  bool get isRunning => _process != null;
  @override
  bool get isProxyEnabled => _proxyEnabled;
  @override
  int get httpPort => _httpPort;
  @override
  int get socksPort => _socksPort;

  @override
  Future<void> start(
    String configJson, {
    String bypassHost = '',
    bool enableTun = false,
    bool globalMode = false,
    bool allowLan = false,
  }) async {
    await prepare(
      configJson,
      bypassHost: bypassHost,
      enableTun: enableTun,
      globalMode: globalMode,
      allowLan: allowLan,
    );
    await activate();
  }

  @override
  Future<void> prepare(
    String configJson, {
    String bypassHost = '',
    bool enableTun = false,
    bool globalMode = false,
    bool allowLan = false,
  }) async {
    _lastConfig = configJson;
    _lastBypassHost = bypassHost;
    _lastTunMode = enableTun;
    _lastGlobalMode = globalMode;
    _lastAllowLan = allowLan;
    final preparationKey = jsonEncode(<Object>[
      configJson,
      bypassHost,
      enableTun,
      globalMode,
      allowLan,
    ]);
    if (isRunning && _preparedKey == preparationKey) return;
    if (isRunning) await stop();
    _upRate = 0;
    _downRate = 0;
    _upTotal = 0;
    _downTotal = 0;
    _lastTrafficAt = null;
    _latency = -1;
    await initialize();
    final exe = await _findCoreExecutable();
    if (exe == null) throw StateError('未找到核心组件，请检查安装目录');
    final config = await _buildSingBoxConfig(
      configJson,
      panelHost: bypassHost,
      enableTun: enableTun,
      globalMode: globalMode,
      allowLan: allowLan,
    );
    final inbounds = config['inbounds'] as List<dynamic>;
    final reservations = <ServerSocket>[];
    for (final raw in inbounds) {
      if (raw is! Map<String, dynamic>) continue;
      if (raw['type'] == 'mixed') {
        final port = await _availablePort(
          raw['listen_port'] as int? ?? 10808,
          reservations,
        );
        raw['listen_port'] = port;
        _httpPort = port;
        _socksPort = port;
      }
    }

    final dir = await Directory.systemTemp.createTemp('heiyao-');
    final cfg = File('${dir.path}${Platform.pathSeparator}runtime.json');
    await cfg.writeAsString(const JsonEncoder.withIndent('  ').convert(config));
    _append(
      'sing-box 配置已生成：mixed 127.0.0.1:$_socksPort'
      '${enableTun ? ' · TUN 已启用' : ''}'
      ' · ${globalMode ? '全局模式' : '规则模式'}',
    );

    for (final socket in reservations) {
      await socket.close();
    }

    final check = await Process.run(
      exe.path,
      ['check', '-c', cfg.path],
      workingDirectory: exe.parent.path,
      runInShell: false,
    );
    if (check.exitCode != 0) {
      _append('sing-box 配置校验失败：${check.stderr}\n${check.stdout}');
      throw StateError('内核配置无效，请检查节点配置或查看诊断日志');
    }
    final checkOutput = '${check.stdout}'.trim();
    if (checkOutput.isNotEmpty) _append(checkOutput);

    final process = await Process.start(
      exe.path,
      ['run', '-c', cfg.path],
      workingDirectory: exe.parent.path,
      runInShell: false,
    );
    _process = process;
    _stopping = false;
    _append('内核进程已创建 PID=${process.pid}');
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_append);
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_append);
    var processExited = false;
    unawaited(
      process.exitCode.then((code) async {
        processExited = true;
        _append('内核进程退出：$code');
        if (identical(_process, process)) {
          _process = null;
          if (!_stopping) {
            _proxyEnabled = false;
            _preparedKey = null;
            await _stopTrafficMonitor();
            await _restoreProxyIfNeeded();
          }
        }
      }),
    );

    final portReady = await _waitForLocalPort(_socksPort, () => processExited);
    if (!portReady) {
      await stop();
      throw StateError(
        processExited ? '内核启动失败，请查看运行诊断日志' : '内核本地端口启动超时，请查看运行诊断日志',
      );
    }
    if (processExited || !identical(_process, process)) {
      await stop();
      throw StateError('内核启动后立即退出，请查看运行诊断日志');
    }
    _preparedKey = preparationKey;
    await _ensureProxyBackup();
    _append('内核已预热待命，系统代理保持关闭');
  }

  @override
  Future<void> activate() async {
    if (!isRunning) throw StateError('内核尚未就绪，请稍后重试');
    if (_proxyEnabled) return;
    try {
      await _setSystemProxy(_httpPort, _lastBypassHost);
    } catch (error) {
      await stop();
      _append('Windows 系统代理设置失败：$error');
      throw StateError('无法启用 Windows 系统代理，请检查系统权限');
    }
    final process = _process;
    if (process == null) {
      await _restoreProxyIfNeeded();
      throw StateError('内核启动后立即退出，请查看运行诊断日志');
    }
    _proxyEnabled = true;
    unawaited(_startTrafficMonitor());
    unawaited(
      _probeProxy().then((latency) {
        if (latency == null || !identical(_process, process)) return;
        _latency = latency;
        _append('线路延迟更新：${latency}ms');
      }),
    );
    _append('本地代理端口已就绪，Windows 系统代理已启用');
  }

  @override
  Future<void> pause() async {
    if (_lastTunMode) {
      await stop();
      return;
    }
    if (!_proxyEnabled) return;
    _proxyEnabled = false;
    try {
      await _restoreProxyIfNeeded(clearBackup: false);
    } finally {
      await _stopTrafficMonitor();
    }
    _append('系统代理已关闭，内核保持热备');
  }

  Future<bool> _waitForLocalPort(int port, bool Function() hasExited) async {
    final stopwatch = Stopwatch()..start();
    while (stopwatch.elapsed < const Duration(seconds: 2) && !hasExited()) {
      try {
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          port,
          timeout: const Duration(milliseconds: 100),
        );
        socket.destroy();
        return true;
      } on SocketException {
        // The core is still binding its local inbound.
      } on TimeoutException {
        // Retry on the next short poll until the shared two-second deadline.
      }
      if (!hasExited()) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    return false;
  }

  Future<File?> _findCoreExecutable() async {
    final executableDirectory = File(Platform.resolvedExecutable).parent;
    final candidates = <File>[
      File(
        '${executableDirectory.path}${Platform.pathSeparator}core'
        '${Platform.pathSeparator}heiyao-core.exe',
      ),
      File(
        '${Directory.current.path}${Platform.pathSeparator}core'
        '${Platform.pathSeparator}heiyao-core.exe',
      ),
    ];
    for (final candidate in candidates) {
      if (await candidate.exists()) return candidate;
    }
    return null;
  }

  Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return Map<String, dynamic>.from(value);
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    return <String, dynamic>{};
  }

  Map<String, dynamic> _splitSettings(Map<String, dynamic> root) {
    final rawOutbounds = root['outbounds'];
    if (rawOutbounds is List) {
      for (final raw in rawOutbounds) {
        if (raw is! Map) continue;
        final outbound = _asMap(raw);
        final type = '${outbound['protocol'] ?? outbound['type'] ?? ''}';
        if (type != 'split-anytls') continue;
        final settings = _asMap(outbound['settings']);
        return settings.isEmpty ? outbound : settings;
      }
    }
    if ('${root['protocol'] ?? root['type'] ?? ''}' == 'split-anytls') {
      final settings = _asMap(root['settings']);
      return settings.isEmpty ? root : settings;
    }
    if (root.containsKey('psk') ||
        root.containsKey('peer_a') ||
        root.containsKey('peer_b')) {
      return root;
    }
    return <String, dynamic>{};
  }

  Map<String, dynamic>? _regularOutbound(Map<String, dynamic> root) {
    const supported = <String>{
      'vless',
      'vmess',
      'trojan',
      'shadowsocks',
      'anytls',
      'hysteria2',
    };
    final candidates = <dynamic>[];
    if (root['outbound'] is Map) candidates.add(root['outbound']);
    if (root['outbounds'] is List) candidates.addAll(root['outbounds'] as List);
    if (root['type'] != null && root['server'] != null) candidates.add(root);
    for (final raw in candidates) {
      if (raw is! Map) continue;
      final outbound = _asMap(raw);
      final type = '${outbound['type'] ?? ''}'.trim().toLowerCase();
      final server = '${outbound['server'] ?? ''}'.trim();
      final rawPort = outbound['server_port'] ?? outbound['port'];
      final port = rawPort is num ? rawPort.toInt() : int.tryParse('$rawPort');
      if (!supported.contains(type) ||
          server.isEmpty ||
          port == null ||
          port <= 0 ||
          port > 65535) {
        continue;
      }
      return <String, dynamic>{
        ...outbound,
        'type': type,
        'server': server,
        'server_port': port,
        'tag': 'split-proxy',
      };
    }
    return null;
  }

  Map<String, dynamic> _decodePolicy(dynamic rawPolicy) {
    if (rawPolicy is String) {
      final decoded = jsonDecode(rawPolicy);
      if (decoded is Map) return _asMap(decoded);
      throw const FormatException('split-anytls policy 必须是 JSON 对象');
    }
    if (rawPolicy is Map) return _asMap(rawPolicy);
    return <String, dynamic>{};
  }

  Map<String, dynamic> _peerEndpoint(
    dynamic rawPeer,
    Map<String, dynamic> policyPeer,
    String peerName,
  ) {
    final policyAddress = '${policyPeer['addr'] ?? ''}'.trim();
    final rawMap = rawPeer is Map ? _asMap(rawPeer) : <String, dynamic>{};
    final rawAddress = rawPeer is String
        ? rawPeer.trim()
        : '${rawMap['addr'] ?? rawMap['address'] ?? ''}'.trim();
    final address = policyAddress.isNotEmpty ? policyAddress : rawAddress;
    late final String server;
    late final int port;
    if (address.isNotEmpty) {
      final uri = Uri.tryParse(
        address.contains('://') ? address : 'tcp://$address',
      );
      if (uri == null ||
          uri.host.isEmpty ||
          uri.port <= 0 ||
          uri.port > 65535) {
        throw FormatException('split-anytls $peerName 地址无效：$address');
      }
      server = uri.host;
      port = uri.port;
    } else {
      server = '${rawMap['server'] ?? ''}'.trim();
      port = rawMap['server_port'] is int
          ? rawMap['server_port'] as int
          : int.tryParse('${rawMap['server_port'] ?? rawMap['port'] ?? ''}') ??
                0;
      if (server.isEmpty || port <= 0 || port > 65535) {
        throw FormatException('split-anytls $peerName 缺少有效 server/server_port');
      }
    }
    return <String, dynamic>{'server': server, 'server_port': port};
  }

  String _normalizeHost(String rawHost) {
    var host = rawHost.trim();
    final uri = Uri.tryParse(host.contains('://') ? host : 'http://$host');
    if (uri != null && uri.host.isNotEmpty) host = uri.host;
    return host.replaceFirst(RegExp(r'\.$'), '').toLowerCase();
  }

  Future<List<String>> _peerIpCidrs(List<Map<String, dynamic>> peers) async {
    final cidrs = <String>{};
    for (final peer in peers) {
      final host = '${peer['server'] ?? ''}'.trim();
      if (host.isEmpty) continue;
      final literal = InternetAddress.tryParse(host);
      if (literal != null) {
        cidrs.add(
          '${literal.address}/${literal.type == InternetAddressType.IPv6 ? 128 : 32}',
        );
        continue;
      }
      try {
        final addresses = await InternetAddress.lookup(host)
            .timeout(const Duration(seconds: 3));
        for (final address in addresses) {
          cidrs.add(
            '${address.address}/${address.type == InternetAddressType.IPv6 ? 128 : 32}',
          );
        }
      } catch (error) {
        _append('无法解析 peer 地址用于防回环：$host · $error');
      }
    }
    return cidrs.toList()..sort();
  }

  Future<Map<String, dynamic>> _buildSingBoxConfig(
    String configJson, {
    required String panelHost,
    required bool enableTun,
    required bool globalMode,
    required bool allowLan,
  }) async {
    final decoded = jsonDecode(configJson);
    if (decoded is! Map) {
      throw const FormatException('面板 xray_config 必须是 JSON 对象');
    }
    final root = _asMap(decoded);
    final settings = _splitSettings(root);
    final outbounds = <Map<String, dynamic>>[];
    final protectedPeers = <Map<String, dynamic>>[];
    if (settings.isNotEmpty) {
      final psk = '${settings['psk'] ?? ''}'.trim();
      if (psk.isEmpty) throw const FormatException('split-anytls 配置缺少 psk');

      final policy = _decodePolicy(settings['policy']);
      final policyPeers = _asMap(policy['peers']);
      final peerAPolicy = _asMap(policyPeers['peer_a']);
      final peerBPolicy = _asMap(policyPeers['peer_b']);
      final peerA = _peerEndpoint(settings['peer_a'], peerAPolicy, 'peer_a');
      final peerB = _peerEndpoint(settings['peer_b'], peerBPolicy, 'peer_b');
      protectedPeers
        ..add(peerA)
        ..add(peerB);
      outbounds.add(<String, dynamic>{
        'type': 'split-anytls',
        'tag': 'split-proxy',
        'psk': psk,
        'fingerprint': '${settings['fingerprint'] ?? 'chrome'}',
        'insecure': settings['insecure'] == true,
        'peer_a': peerA,
        'peer_b': peerB,
        'policy': policy,
        if ('${settings['sni'] ?? ''}'.trim().isNotEmpty)
          'sni': '${settings['sni']}'.trim(),
        if (settings['handshake_timeout'] != null)
          'handshake_timeout': settings['handshake_timeout'],
        if (settings['open_stream_timeout'] != null)
          'open_stream_timeout': settings['open_stream_timeout'],
      });
    } else {
      final outbound = _regularOutbound(root);
      if (outbound == null) {
        throw const FormatException('面板没有返回可支持的节点出站');
      }
      outbounds.add(outbound);
      protectedPeers.add(<String, dynamic>{
        'server': outbound['server'],
        'server_port': outbound['server_port'],
      });
    }
    outbounds.add(<String, dynamic>{'type': 'direct', 'tag': 'direct'});
    final inbounds = <Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': allowLan ? '0.0.0.0' : '127.0.0.1',
        'listen_port': 10808,
      },
    ];
    if (enableTun) {
      inbounds.add(<String, dynamic>{
        'type': 'tun',
        'tag': 'tun-in',
        'interface_name': 'HeiyaoTUN',
        'address': <String>['172.19.0.1/30'],
        'auto_route': true,
        'strict_route': true,
        'stack': 'gvisor',
      });
    }

    final normalizedPanelHost = _normalizeHost(panelHost);
    final dnsRules = <Map<String, dynamic>>[];
    if (normalizedPanelHost.isNotEmpty &&
        InternetAddress.tryParse(normalizedPanelHost) == null) {
      dnsRules.add(<String, dynamic>{
        'domain': <String>[normalizedPanelHost],
        'action': 'route',
        'server': 'dns-direct',
      });
    }
    final peerCidrs = await _peerIpCidrs(protectedPeers);
    final routeRules = <Map<String, dynamic>>[
      <String, dynamic>{'action': 'sniff'},
      <String, dynamic>{'protocol': 'dns', 'action': 'hijack-dns'},
      if (!globalMode)
        <String, dynamic>{'ip_is_private': true, 'outbound': 'direct'},
      if (peerCidrs.isNotEmpty)
        <String, dynamic>{'ip_cidr': peerCidrs, 'outbound': 'direct'},
    ];

    var level =
        '${_asMap(root['log'])['loglevel'] ?? _asMap(root['log'])['level'] ?? 'info'}'
            .toLowerCase();
    if (level == 'warning') level = 'warn';
    if (!const <String>{
      'trace',
      'debug',
      'info',
      'warn',
      'error',
      'fatal',
      'panic',
    }.contains(level)) {
      level = 'info';
    }
    return <String, dynamic>{
      'log': <String, dynamic>{'level': level},
      'dns': <String, dynamic>{
        'servers': <Map<String, dynamic>>[
          <String, dynamic>{
            'tag': 'dns-remote',
            'type': 'udp',
            'server': '8.8.8.8',
            'detour': 'split-proxy',
          },
          <String, dynamic>{
            'tag': 'dns-direct',
            'type': 'udp',
            'server': '223.5.5.5',
          },
        ],
        'rules': dnsRules,
        'final': 'dns-remote',
      },
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': <String, dynamic>{
        'auto_detect_interface': true,
        'default_domain_resolver': 'dns-direct',
        'rules': routeRules,
        'final': 'split-proxy',
      },
      'experimental': <String, dynamic>{
        'clash_api': <String, dynamic>{'external_controller': '127.0.0.1:9090'},
      },
    };
  }

  Future<int> _availablePort(
    int preferred,
    List<ServerSocket> reservations,
  ) async {
    if (preferred > 0) {
      try {
        final socket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          preferred,
        );
        reservations.add(socket);
        return preferred;
      } on SocketException {
        _append('本地端口 $preferred 占用，寻找空闲端口');
      }
    }
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    reservations.add(socket);
    return socket.port;
  }

  Future<int?> _probeProxy() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..findProxy = (_) => 'PROXY 127.0.0.1:$_httpPort';
    final uri = Uri.parse('http://cp.cloudflare.com/generate_204');
    try {
      // Discard the first request so DNS, TCP, proxy negotiation, and the
      // outbound's first handshake do not inflate the displayed latency.
      await _performLatencyRequest(
        client,
        uri,
      ).timeout(const Duration(seconds: 3));
      final stopwatch = Stopwatch()..start();
      final status = await _performLatencyRequest(
        client,
        uri,
      ).timeout(const Duration(seconds: 3));
      stopwatch.stop();
      if (status != HttpStatus.noContent && status != HttpStatus.ok) {
        throw HttpException('线路探测返回 HTTP $status', uri: uri);
      }
      return stopwatch.elapsedMilliseconds;
    } catch (error) {
      _append('Clash API 延迟探测失败：$error');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<int> _performLatencyRequest(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  }

  Future<void> _startTrafficMonitor() async {
    await _trafficSubscription?.cancel();
    _trafficClient?.close(force: true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(Uri.parse('http://127.0.0.1:9090/traffic'))
          .timeout(const Duration(seconds: 5));
      request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (_stopping || _process == null) {
        client.close(force: true);
        return;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Clash API traffic 返回 HTTP ${response.statusCode}');
      }
      _trafficClient = client;
      _trafficSubscription = response
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _handleTrafficLine,
            onError: (Object error) {
              _append('Clash API 流量订阅失败：$error');
            },
            onDone: () {
              _append('Clash API 流量订阅已关闭');
            },
          );
      _append('Clash API 实时流量订阅已启动');
    } catch (error) {
      client.close(force: true);
      _append('Clash API 流量订阅失败：$error');
    }
  }

  void _handleTrafficLine(String rawLine) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith(':')) return;
    if (line.startsWith('data:')) line = line.substring(5).trim();
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) return;
      final up = decoded['up'] is num
          ? (decoded['up'] as num).toDouble()
          : double.tryParse('${decoded['up'] ?? 0}') ?? 0;
      final down = decoded['down'] is num
          ? (decoded['down'] as num).toDouble()
          : double.tryParse('${decoded['down'] ?? 0}') ?? 0;
      final now = DateTime.now();
      final previous = _lastTrafficAt;
      if (previous != null) {
        final elapsed =
            now.difference(previous).inMicroseconds /
            Duration.microsecondsPerSecond;
        if (elapsed > 0) {
          _upTotal += (_upRate * elapsed).round();
          _downTotal += (_downRate * elapsed).round();
        }
      }
      _upRate = up.round().clamp(0, 1 << 62).toInt();
      _downRate = down.round().clamp(0, 1 << 62).toInt();
      _lastTrafficAt = now;
    } catch (error) {
      _append('解析 Clash API 流量数据失败：$error');
    }
  }

  Future<void> _stopTrafficMonitor() async {
    try {
      await _trafficSubscription?.cancel();
    } catch (error) {
      _append('关闭 Clash API 流量订阅失败：$error');
    }
    _trafficSubscription = null;
    _trafficClient?.close(force: true);
    _trafficClient = null;
    _lastTrafficAt = null;
    _upRate = 0;
    _downRate = 0;
  }

  Future<String> _runPowerShell(String script) async {
    final result = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ]);
    if (result.exitCode != 0) {
      throw StateError(
        '${result.stderr}'.trim().isEmpty
            ? 'Windows 系统代理操作失败'
            : '${result.stderr}'.trim(),
      );
    }
    return '${result.stdout}'.trim();
  }

  Future<void> _ensureProxyBackup({bool refresh = false}) async {
    final local =
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    final dir = Directory('$local${Platform.pathSeparator}HeiyaoNetwork');
    await dir.create(recursive: true);
    _backupPath = '${dir.path}${Platform.pathSeparator}proxy-backup.json';
    final backup = File(_backupPath);
    if (!refresh && await backup.exists()) return;
    try {
      final snapshot = await _proxyChannel.invokeMapMethod<String, dynamic>(
        'snapshot',
      );
      if (snapshot != null) {
        await backup.writeAsString(jsonEncode(snapshot));
        return;
      }
    } on PlatformException catch (error) {
      _append('原生代理备份不可用，使用兼容路径：${error.message ?? error.code}');
    } on MissingPluginException {
      _append('原生代理备份通道不可用，使用兼容路径');
    }
    final snapshotScript = r'''
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$o=Get-ItemProperty -Path $key
$r=@{}
foreach($n in @('ProxyEnable','ProxyServer','ProxyOverride','AutoConfigURL','AutoDetect')) {
  $p=$o.PSObject.Properties[$n]
  if($null -eq $p){$r[$n]=@{exists=$false}}else{$r[$n]=@{exists=$true;value=$p.Value}}
}
$r | ConvertTo-Json -Compress
''';
    await backup.writeAsString(await _runPowerShell(snapshotScript));
  }

  Future<void> _setSystemProxy(int port, String panelHost) async {
    // Take the final registry snapshot in the native runner immediately before
    // activation so user changes made while the core was warm are preserved.
    await _ensureProxyBackup(refresh: true);
    final bypass = <String>{
      'localhost',
      '127.*',
      '192.168.*',
      '10.*',
      '172.16.*',
      '172.17.*',
      '172.18.*',
      '172.19.*',
      '172.20.*',
      '172.21.*',
      '172.22.*',
      '172.23.*',
      '172.24.*',
      '172.25.*',
      '172.26.*',
      '172.27.*',
      '172.28.*',
      '172.29.*',
      '172.30.*',
      '172.31.*',
      '*.local',
      '<local>',
    };
    if (panelHost.isNotEmpty) bypass.add(panelHost);
    final override = bypass.join(';');
    try {
      await _proxyChannel.invokeMethod<void>('enable', <String, Object>{
        'port': port,
        'bypass': override,
      });
      return;
    } on PlatformException catch (error) {
      _append('原生代理启用失败，使用兼容路径：${error.message ?? error.code}');
    } on MissingPluginException {
      _append('原生代理通道不可用，使用兼容路径');
    }
    final setScript =
        r'''
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Set-ItemProperty -Path $key -Name ProxyEnable -Value 1
Set-ItemProperty -Path $key -Name AutoDetect -Value 0
Set-ItemProperty -Path $key -Name ProxyServer -Value '127.0.0.1:PORT'
Set-ItemProperty -Path $key -Name ProxyOverride -Value 'BYPASS'
Remove-ItemProperty -Path $key -Name AutoConfigURL -ErrorAction SilentlyContinue
Add-Type -Namespace Native -Name WinInet -MemberDefinition '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr h, int o, IntPtr b, int l);'
[Native.WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
[Native.WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
'''
            .replaceAll('PORT', port.toString())
            .replaceAll('BYPASS', override.replaceAll("'", "''"));
    await _runPowerShell(setScript);
  }

  Future<void> _restoreProxyIfNeeded({bool clearBackup = true}) async {
    if (_backupPath.isEmpty) {
      final local =
          Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
      _backupPath =
          '$local${Platform.pathSeparator}HeiyaoNetwork${Platform.pathSeparator}proxy-backup.json';
    }
    final backup = File(_backupPath);
    if (!await backup.exists()) return;
    final backupJson = await backup.readAsString();
    try {
      final decoded = jsonDecode(backupJson);
      if (decoded is Map) {
        await _proxyChannel.invokeMethod<void>('restore', <String, Object>{
          'backup': Map<String, dynamic>.from(decoded),
        });
        if (clearBackup) await backup.delete();
        _append('Windows 系统代理已恢复');
        return;
      }
    } on PlatformException catch (error) {
      _append('原生代理恢复失败，使用兼容路径：${error.message ?? error.code}');
    } on MissingPluginException {
      _append('原生代理恢复通道不可用，使用兼容路径');
    }
    final encoded = base64Encode(utf8.encode(backupJson));
    final script =
        r'''
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$j=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('DATA')) | ConvertFrom-Json
foreach($n in @('ProxyEnable','ProxyServer','ProxyOverride','AutoConfigURL','AutoDetect')) {
  $entry=$j.$n
  if($entry.exists){Set-ItemProperty -Path $key -Name $n -Value $entry.value}
  else{Remove-ItemProperty -Path $key -Name $n -ErrorAction SilentlyContinue}
}
Add-Type -Namespace Native -Name WinInet -MemberDefinition '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr h, int o, IntPtr b, int l);'
[Native.WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
[Native.WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
'''
            .replaceAll('DATA', encoded);
    await _runPowerShell(script);
    if (clearBackup) await backup.delete();
    _append('Windows 系统代理已恢复');
  }

  void _append(String line) {
    _logs.add(line);
    if (_logs.length > 300) _logs.removeAt(0);
  }

  @override
  Future<void> stop() async {
    final process = _process;
    _stopping = true;
    _proxyEnabled = false;
    try {
      await _restoreProxyIfNeeded();
    } catch (error) {
      _append('恢复系统代理失败：$error');
    }
    try {
      final previous = _lastTrafficAt;
      if (previous != null) {
        final elapsed =
            DateTime.now().difference(previous).inMicroseconds /
            Duration.microsecondsPerSecond;
        if (elapsed > 0) {
          _upTotal += (_upRate * elapsed).round();
          _downTotal += (_downRate * elapsed).round();
        }
      }
      if (process != null) {
        _append('正在停止内核进程 PID=${process.pid}');
        process.kill();
        try {
          await process.exitCode.timeout(const Duration(seconds: 1));
        } on TimeoutException {
          final killer = await Process.start('taskkill.exe', [
            '/PID',
            '${process.pid}',
            '/T',
            '/F',
          ], runInShell: false);
          await killer.exitCode.timeout(const Duration(seconds: 1));
          await process.exitCode.timeout(const Duration(seconds: 1));
        }
        if (identical(_process, process)) _process = null;
        _append('内核进程已退出，监听端口已释放');
      }
    } finally {
      await _stopTrafficMonitor();
      _preparedKey = null;
      _stopping = false;
    }
  }

  @override
  Future<void> toggle() async {
    if (isProxyEnabled) {
      await pause();
    } else if (isRunning) {
      await activate();
    } else if (_lastConfig != null) {
      await start(
        _lastConfig!,
        bypassHost: _lastBypassHost,
        enableTun: _lastTunMode,
        globalMode: _lastGlobalMode,
        allowLan: _lastAllowLan,
      );
    } else {
      throw StateError('请先登录并选择线路，再从托盘连接');
    }
  }

  @override
  Future<void> restart(String configJson) => start(
    configJson,
    bypassHost: _lastBypassHost,
    enableTun: _lastTunMode,
    globalMode: _lastGlobalMode,
    allowLan: _lastAllowLan,
  );

  @override
  Future<VpnStats> getStats() async => VpnStats(
    upBytes: _process == null ? 0 : _upRate,
    downBytes: _process == null ? 0 : _downRate,
    upTotalBytes: _upTotal,
    downTotalBytes: _downTotal,
    latencyMs: _latency < 0 ? null : _latency,
  );

  @override
  Future<List<String>> getLogs() async => List.unmodifiable(_logs);
}

class NativeVpnEngine implements VpnEngine {
  static const _methods = MethodChannel('com.heiyao.network/vpn');
  static const events = EventChannel('com.heiyao.network/vpn/events');
  bool _running = false;
  bool _proxyActive = false;
  String? _config;
  String _bypassHost = '';
  bool _enableTun = false;
  bool _globalMode = false;
  bool _allowLan = false;
  @override
  bool get isRunning => _running;
  @override
  bool get isProxyEnabled => _proxyActive;
  @override
  int get httpPort => 10808;
  @override
  int get socksPort => 10808;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> toggle() async {
    if (_proxyActive) {
      await pause();
    } else if (_running) {
      await activate();
    } else if (_config != null) {
      await start(
        _config!,
        bypassHost: _bypassHost,
        enableTun: _enableTun,
        globalMode: _globalMode,
        allowLan: _allowLan,
      );
    }
  }

  @override
  Future<void> prepare(
    String configJson, {
    String bypassHost = '',
    bool enableTun = false,
    bool globalMode = false,
    bool allowLan = false,
  }) async {
    _config = configJson;
    _bypassHost = bypassHost;
    _enableTun = enableTun;
    _globalMode = globalMode;
    _allowLan = allowLan;
  }

  @override
  Future<void> activate() async {
    if (!_running && _config != null) {
      await start(
        _config!,
        bypassHost: _bypassHost,
        enableTun: _enableTun,
        globalMode: _globalMode,
        allowLan: _allowLan,
      );
      return;
    }
    if (!_proxyActive) {
      await _methods.invokeMethod<void>('resume');
      _proxyActive = true;
    }
  }

  @override
  Future<void> pause() async {
    if (_proxyActive) await _methods.invokeMethod<void>('pause');
    _proxyActive = false;
  }

  @override
  Future<void> start(
    String configJson, {
    String bypassHost = '',
    bool enableTun = false,
    bool globalMode = false,
    bool allowLan = false,
  }) async {
    await prepare(
      configJson,
      bypassHost: bypassHost,
      enableTun: enableTun,
      globalMode: globalMode,
      allowLan: allowLan,
    );
    await _methods.invokeMethod('start', {
      'config': configJson,
      'enableTun': enableTun,
      'globalMode': globalMode,
      'allowLan': allowLan,
      'bypassHost': bypassHost,
    });
    _running = true;
    _proxyActive = true;
  }

  @override
  Future<void> stop() async {
    await _methods.invokeMethod('stop');
    _running = false;
    _proxyActive = false;
  }

  @override
  Future<void> restart(String configJson) async {
    await _methods.invokeMethod('restart', {'config': configJson});
    _running = true;
    _proxyActive = true;
  }

  @override
  Future<VpnStats> getStats() async => const VpnStats();
  @override
  Future<List<String>> getLogs() async => const [];
}
