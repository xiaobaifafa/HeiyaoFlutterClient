import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/panel_client.dart';
import '../api/user_error.dart';
import '../vpn/vpn_engine.dart';
import 'node_latency.dart';
import 'subscription_cache.dart';

class SessionController extends ChangeNotifier {
  SessionController(this.engine) {
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_pollEngine());
    });
  }

  static const _tunKey = 'heiyao.settings.tun';
  static const _allowLanKey = 'heiyao.settings.allow_lan';
  static const _globalKey = 'heiyao.settings.global_route';
  static const _failoverKey = 'heiyao.settings.failover';
  static const _scaleKey = 'heiyao.settings.scale';
  static const _languageKey = 'heiyao.settings.language';
  static const _selectedGroupKey = 'heiyao.settings.selected_node';
  static const _lastReadNoticeKey = 'last_read_notice_id';

  final VpnEngine engine;
  final SubscriptionCacheStore _subscriptionCache = SubscriptionCacheStore();
  late final Timer _statsTimer;
  PanelClient? panel;
  List<dynamic> groups = const <dynamic>[];
  Map<String, dynamic> account = const <String, dynamic>{};
  PanelSiteConfig siteConfig = const PanelSiteConfig();
  List<PanelNotice> notices = const <PanelNotice>[];
  final Map<String, NodeLatency> nodeLatencies = <String, NodeLatency>{};
  String _rawSubscriptionConfig = '';
  DateTime? _subscriptionUpdatedAt;
  final Map<String, String> _nodeConfigCache = <String, String>{};
  final Map<String, DateTime> _nodeConfigCacheAt = <String, DateTime>{};
  final Map<String, Future<String>> _nodeConfigTasks =
      <String, Future<String>>{};
  bool hasUnreadNotice = false;
  String selectedGroupId = '';
  String accountEmail = '';
  String? errorMessage;
  VpnStats stats = const VpnStats();
  bool loading = true;
  bool authenticated = false;
  bool connecting = false;
  bool connected = false;
  bool tunEnabled = false;
  bool allowLan = false;
  bool globalMode = false;
  bool failoverEnabled = true;
  double scale = 1;
  String language = '简体中文';
  DateTime? connectedAt;
  bool _polling = false;
  bool _failoverInProgress = false;
  bool _shuttingDown = false;
  bool _noticesBeingViewed = false;
  Future<void>? _connectionTask;
  Future<void>? _initializationTask;
  Future<void>? _warmTask;
  Future<void>? _authInvalidationTask;
  String? _warmNodeId;
  String? _preparedNodeKey;
  int _nodeProbeGeneration = 0;

  Set<String> get nodesBeingMeasured => nodeLatencies.entries
      .where((entry) => entry.value.status == NodeLatencyStatus.testing)
      .map((entry) => entry.key)
      .toSet();

  Future<void> restore() async {
    PanelClient? client;
    try {
      if (_shuttingDown) return;
      final preferences = await SharedPreferences.getInstance();
      if (_shuttingDown) return;
      tunEnabled = preferences.getBool(_tunKey) ?? false;
      allowLan = preferences.getBool(_allowLanKey) ?? false;
      globalMode = preferences.getBool(_globalKey) ?? false;
      failoverEnabled = preferences.getBool(_failoverKey) ?? true;
      scale = (preferences.getDouble(_scaleKey) ?? 1)
          .clamp(.9, 1.15)
          .toDouble();
      language = preferences.getString(_languageKey) == 'English'
          ? 'English'
          : '简体中文';
      selectedGroupId = preferences.getString(_selectedGroupKey) ?? '';
      final token = preferences.getString('heiyao.panel.auth_data');
      SubscriptionCacheSnapshot? cachedSubscription;
      try {
        cachedSubscription = await _subscriptionCache.read();
      } catch (error) {
        debugPrint('[Heiyao nodes] unable to read local cache: $error');
      }
      if (token == null || token.isEmpty) {
        cachedSubscription = null;
        try {
          await _subscriptionCache.clear();
        } catch (error) {
          debugPrint('[Heiyao nodes] unable to clear stale cache: $error');
        }
      }
      final initializationTask = engine.initialize();
      _initializationTask = initializationTask;
      await initializationTask;
      if (_shuttingDown) return;
      if (token != null && token.isNotEmpty) {
        client = PanelClient();
        _bindPanelClient(client);
        await client.restoreToken();
        try {
          final validatedAccount = await client.userInfo();
          if (_shuttingDown) return;
          if (validatedAccount.isEmpty) {
            await client.logout();
            await _subscriptionCache.clear();
            throw StateError('无法验证登录状态，请重新登录');
          }
          final authenticatedAs = _accountIdentifier(validatedAccount);
          if (cachedSubscription != null &&
              cachedSubscription.accountId == authenticatedAs) {
            _applyCachedSubscription(cachedSubscription);
          } else if (cachedSubscription != null) {
            await _clearSubscriptionCache();
            groups = const <dynamic>[];
            nodeLatencies.clear();
            selectedGroupId = '';
          }
          panel = client;
          authenticated = true;
          accountEmail = '${validatedAccount['email'] ?? ''}';
          account = validatedAccount;
          connected = engine.isProxyEnabled;
          if (connected) connectedAt = DateTime.now();
          if (!connected && groups.isNotEmpty) {
            unawaited(_warmSelectedNode());
            unawaited(_probeNodeLatencies());
          }
          loading = false;
          notifyListeners();
          unawaited(_loadAccountAndGroups(initialUserInfo: validatedAccount));
        } catch (error) {
          if (error is DioException && error.response?.statusCode == 401) {
            await client.logout();
            await _clearSubscriptionCache();
          }
          panel = null;
          authenticated = false;
          groups = const <dynamic>[];
          nodeLatencies.clear();
          selectedGroupId = '';
          errorMessage = _readableError(error);
        }
      }
    } catch (error) {
      errorMessage = _readableError(error);
    } finally {
      loading = false;
      if (!_shuttingDown) notifyListeners();
    }
  }

  void _bindPanelClient(PanelClient client) {
    client.onUnauthorized = () => unawaited(_handleUnauthorized(client));
  }

  Future<void> _handleUnauthorized(PanelClient client) async {
    if (!identical(panel, client) || _shuttingDown) return;
    final existing = _authInvalidationTask;
    if (existing != null) return existing;
    late final Future<void> task;
    task = logout().whenComplete(() {
      if (identical(_authInvalidationTask, task)) {
        _authInvalidationTask = null;
      }
    });
    _authInvalidationTask = task;
    await task;
  }

  String _accountIdentifier(Map<String, dynamic> info) =>
      '${info['email'] ?? info['user_id'] ?? info['id'] ?? ''}'
          .trim()
          .toLowerCase();

  void _applyCachedSubscription(SubscriptionCacheSnapshot snapshot) {
    groups = snapshot.nodes;
    _rawSubscriptionConfig = snapshot.rawConfig;
    _subscriptionUpdatedAt = snapshot.updatedAt;
    final cachedSelection = snapshot.selectedNodeId;
    selectedGroupId =
        groups.any((node) => '${node['id'] ?? ''}' == cachedSelection)
        ? cachedSelection
        : (groups.isEmpty ? '' : '${groups.first['id']}');
    _initializeNodeLatencies();
  }

  Future<PanelSiteConfig> loadSiteConfig([
    String base = PanelClient.defaultBaseUrl,
  ]) async {
    final client = PanelClient(base);
    siteConfig = await client.siteConfig();
    notifyListeners();
    return siteConfig;
  }

  Future<void> login({
    String base = PanelClient.defaultBaseUrl,
    required String email,
    required String password,
    required bool rememberAccount,
  }) async {
    final client = PanelClient(base);
    _bindPanelClient(client);
    connecting = true;
    errorMessage = null;
    notifyListeners();
    try {
      await client.login(email, password);
      await PanelClient.rememberEmail(rememberAccount ? email : null);
      await _acceptSession(client, email);
    } catch (error) {
      errorMessage = _readableError(error);
      rethrow;
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  Future<void> register({
    String base = PanelClient.defaultBaseUrl,
    required String email,
    required String password,
    required String inviteCode,
    required String emailCode,
    String turnstileToken = '',
    String recaptchaData = '',
    bool useTurnstile = false,
    required bool rememberAccount,
  }) async {
    final client = PanelClient(base);
    _bindPanelClient(client);
    connecting = true;
    errorMessage = null;
    notifyListeners();
    try {
      final token = await client.register(
        email: email,
        password: password,
        inviteCode: inviteCode,
        emailCode: emailCode,
        turnstileToken: turnstileToken,
        recaptchaData: recaptchaData,
        useTurnstile: useTurnstile,
      );
      if (token == null) await client.login(email, password);
      await PanelClient.rememberEmail(rememberAccount ? email : null);
      await _acceptSession(client, email);
    } catch (error) {
      errorMessage = _readableError(error);
      rethrow;
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  Future<void> _acceptSession(PanelClient client, String email) async {
    final nextAccount = email.trim().toLowerCase();
    final currentAccount = accountEmail.trim().toLowerCase();
    if (currentAccount.isNotEmpty && currentAccount != nextAccount) {
      await _subscriptionCache.clear();
      groups = const <dynamic>[];
      nodeLatencies.clear();
      selectedGroupId = '';
      _rawSubscriptionConfig = '';
      _subscriptionUpdatedAt = null;
    }
    panel = client;
    authenticated = true;
    accountEmail = email.trim();
    selectedGroupId = '';
    await _loadAccountAndGroups();
  }

  Future<void> _loadAccountAndGroups({
    Map<String, dynamic>? initialUserInfo,
  }) async {
    if (_shuttingDown) return;
    final client = panel;
    if (client == null) return;
    siteConfig = await client.siteConfig().catchError(
      (_) => const PanelSiteConfig(),
    );
    Map<String, dynamic> loadedSubscription = <String, dynamic>{};
    var subscriptionInfoAvailable = true;
    try {
      loadedSubscription = await client.getSubscribe();
    } catch (_) {
      subscriptionInfoAvailable = false;
      // Cached nodes stay available when the panel is temporarily offline.
    }
    final loadedAccount =
        initialUserInfo ??
        await client.userInfo().catchError((_) => <String, dynamic>{});
    if (_shuttingDown) return;
    account = <String, dynamic>{...loadedAccount, ...loadedSubscription};
    final refreshed = await _fetchAndApplyNodes(
      client,
      loadedSubscription,
      subscriptionInfoAvailable: subscriptionInfoAvailable,
    );
    if (!refreshed && groups.isNotEmpty) {
      debugPrint('[Heiyao nodes] refresh failed; keeping cached nodes');
    }
    final email = account['email']?.toString();
    if (email != null && email.isNotEmpty) accountEmail = email;
    notifyListeners();
    if (!connected && groups.isNotEmpty) {
      unawaited(_warmSelectedNode());
      unawaited(_probeNodeLatencies());
    }
  }

  Future<bool> _fetchAndApplyNodes(
    PanelClient client,
    Map<String, dynamic> loadedSubscription, {
    bool subscriptionInfoAvailable = true,
  }) async {
    NodeSubscriptionResult result;
    try {
      result = await client.fetchNodes(
        subscription: loadedSubscription,
        subscriptionInfoAvailable: subscriptionInfoAvailable,
      );
    } catch (error) {
      debugPrint('[Heiyao nodes] subscription refresh failed: $error');
      return false;
    }
    // A partial result can mean one of the subscription sources timed out or
    // returned malformed data. Keep the last known-good list and disk cache
    // untouched until every configured source has produced a valid result.
    if (result.partialFailure) return false;

    groups = result.nodes;
    if (result.rawConfig.isNotEmpty) _rawSubscriptionConfig = result.rawConfig;
    _subscriptionUpdatedAt = result.fetchedAt;
    if (groups.isEmpty) {
      selectedGroupId = '';
    } else if (!groups.any(
      (node) => '${node['id'] ?? ''}' == selectedGroupId,
    )) {
      selectedGroupId = '${groups.first['id'] ?? ''}';
    }
    _initializeNodeLatencies();
    if (selectedGroupId.isNotEmpty) {
      await _persistSelectedGroup(selectedGroupId);
      await _writeSubscriptionCache();
    } else {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_selectedGroupKey, '');
      await _clearSubscriptionCache();
    }
    _nodeConfigCache.clear();
    _nodeConfigCacheAt.clear();
    return true;
  }

  void _initializeNodeLatencies() {
    final ids = groups
        .whereType<Map>()
        .map((node) => '${node['id'] ?? ''}')
        .where((id) => id.isNotEmpty)
        .toSet();
    nodeLatencies.removeWhere((id, _) => !ids.contains(id));
    for (final id in ids) {
      nodeLatencies.putIfAbsent(id, NodeLatency.untested);
    }
  }

  Future<void> _writeSubscriptionCache() async {
    final accountId = accountEmail.trim().toLowerCase();
    final nodes = groups
        .whereType<Map>()
        .map((node) => node.map((key, value) => MapEntry('$key', value)))
        .toList(growable: false);
    if (accountId.isEmpty || nodes.isEmpty) return;
    try {
      await _subscriptionCache.write(
        SubscriptionCacheSnapshot(
          accountId: accountId,
          rawConfig: _rawSubscriptionConfig,
          nodes: nodes,
          selectedNodeId: selectedGroupId,
          updatedAt: _subscriptionUpdatedAt ?? DateTime.now(),
        ),
      );
    } catch (error) {
      debugPrint('[Heiyao nodes] unable to save local cache: $error');
    }
  }

  Future<void> _clearSubscriptionCache() async {
    try {
      await _subscriptionCache.clear();
    } catch (error) {
      debugPrint('[Heiyao nodes] unable to clear local cache: $error');
    }
  }

  /// Loads announcements in the background. Callers should not await this on
  /// the authentication or first-frame path.
  Future<void> refreshNotices() async {
    final client = panel;
    if (client == null || _shuttingDown) return;
    try {
      final loaded = await client.fetchNotices();
      if (_shuttingDown || !authenticated || !identical(panel, client)) return;
      notices = loaded;
      if (_noticesBeingViewed) {
        await markNoticesRead(loaded);
        return;
      }
      final preferences = await SharedPreferences.getInstance();
      final lastRead = preferences.get(_lastReadNoticeKey)?.toString();
      if (_noticesBeingViewed) {
        await markNoticesRead(loaded);
        return;
      }
      final latestId = loaded.isEmpty ? null : loaded.first.id;
      final latestNumber = int.tryParse(latestId ?? '');
      final lastReadNumber = int.tryParse(lastRead ?? '');
      hasUnreadNotice =
          latestId != null &&
          (lastRead == null ||
              (latestNumber != null && lastReadNumber != null
                  ? latestNumber > lastReadNumber
                  : latestId != lastRead));
      notifyListeners();
    } catch (_) {
      // Announcements are optional and never block the primary client UI.
    }
  }

  Future<void> markNoticesRead([List<PanelNotice>? loaded]) async {
    if (loaded != null) notices = loaded;
    final latestId = notices.isEmpty ? null : notices.first.id;
    hasUnreadNotice = false;
    notifyListeners();
    if (latestId != null && latestId.isNotEmpty) {
      try {
        final preferences = await SharedPreferences.getInstance();
        await preferences.setString(_lastReadNoticeKey, latestId);
      } catch (_) {
        // The notice list remains readable if local persistence is unavailable.
      }
    }
  }

  void beginNoticeViewing() {
    _noticesBeingViewed = true;
    unawaited(markNoticesRead());
  }

  void endNoticeViewing() {
    _noticesBeingViewed = false;
  }

  Future<void> refreshNodes() async {
    final client = panel;
    if (client == null) return;
    try {
      Map<String, dynamic> loadedSubscription = <String, dynamic>{};
      var subscriptionInfoAvailable = true;
      try {
        loadedSubscription = await client.getSubscribe();
      } catch (_) {
        subscriptionInfoAvailable = false;
        // A failed subscribe-info request must not erase the current list.
      }
      if (loadedSubscription.isNotEmpty) {
        account = <String, dynamic>{...account, ...loadedSubscription};
      }
      final refreshed = await _fetchAndApplyNodes(
        client,
        loadedSubscription,
        subscriptionInfoAvailable: subscriptionInfoAvailable,
      );
      if (!refreshed) {
        throw StateError('刷新失败，已保留当前线路');
      }
      if (connected) {
        try {
          stats = await engine.getStats();
        } catch (_) {
          // A stats read failure does not invalidate the newly fetched nodes.
        }
      }
      errorMessage = null;
    } catch (error) {
      errorMessage = _readableError(error);
      rethrow;
    } finally {
      notifyListeners();
    }
    if (!connected) unawaited(_probeNodeLatencies());
    if (!connected) unawaited(_warmSelectedNode());
  }

  Future<String> _loadNodeConfig(String id) {
    final cached = _nodeConfigCache[id];
    final cachedAt = _nodeConfigCacheAt[id];
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 5)) {
      return Future<String>.value(cached);
    }
    final pending = _nodeConfigTasks[id];
    if (pending != null) return pending;
    final client = panel;
    if (client == null) return Future<String>.error(StateError('请先登录黑曜加速器账号'));
    late final Future<String> task;
    Map<String, dynamic>? selectedGroup;
    for (final rawGroup in groups) {
      if (rawGroup is Map && '${rawGroup['id'] ?? ''}' == id) {
        selectedGroup = rawGroup.map((key, value) => MapEntry('$key', value));
        break;
      }
    }
    task =
        (selectedGroup == null
                ? client.config(id)
                : client.configForGroup(selectedGroup))
            .then((config) {
              _nodeConfigCache[id] = config;
              _nodeConfigCacheAt[id] = DateTime.now();
              return config;
            })
            .whenComplete(() {
              if (identical(_nodeConfigTasks[id], task)) {
                _nodeConfigTasks.remove(id);
              }
            });
    _nodeConfigTasks[id] = task;
    return task;
  }

  Future<void> _warmSelectedNode() async {
    if (_shuttingDown ||
        !authenticated ||
        panel == null ||
        selectedGroupId.isEmpty) {
      return;
    }
    final nodeId = selectedGroupId;
    final nodeKey = '$nodeId|$globalMode|$allowLan|$tunEnabled';
    if (_preparedNodeKey == nodeKey && engine.isRunning) return;
    final existing = _warmTask;
    if (existing != null) {
      await existing;
      if (_shuttingDown) return;
      if (_preparedNodeKey == nodeKey && engine.isRunning) return;
    }
    _warmNodeId = nodeId;
    final task = () async {
      try {
        final config = await _loadNodeConfig(nodeId);
        if (_shuttingDown || selectedGroupId != nodeId) return;
        final client = panel;
        if (client == null) return;
        await engine.prepare(
          config,
          bypassHost: Uri.tryParse(client.originalBase)?.host ?? '',
          // TUN routes must not be installed until the user connects. Keep a
          // safe loopback-only process warm; connect replaces it with the
          // selected TUN config when TUN mode is selected.
          enableTun: false,
          globalMode: globalMode,
          allowLan: allowLan,
        );
        _preparedNodeKey = nodeKey;
      } catch (_) {
        // Warmup is opportunistic. A regular connect reports the detailed
        // error if the node cannot be prepared.
      } finally {
        if (_warmNodeId == nodeId) _warmNodeId = null;
      }
    }();
    _warmTask = task;
    await task;
    if (identical(_warmTask, task)) _warmTask = null;
  }

  Future<void> _probeNodeLatencies() async {
    final client = panel;
    if (client == null || connected || _shuttingDown || groups.isEmpty) return;
    final generation = ++_nodeProbeGeneration;
    final pending = groups
        .whereType<Map>()
        .map((group) => Map<String, dynamic>.from(group))
        .where((group) => '${group['id'] ?? ''}'.isNotEmpty)
        .toList(growable: false);
    final ids = pending.map((group) => '${group['id']}').toSet();
    nodeLatencies.removeWhere((id, _) => !ids.contains(id));
    for (final id in ids) {
      nodeLatencies[id] = const NodeLatency.testing();
    }
    notifyListeners();

    var nextIndex = 0;
    Future<void> worker() async {
      while (generation == _nodeProbeGeneration &&
          nextIndex < pending.length &&
          !_shuttingDown &&
          !connected) {
        final group = pending[nextIndex++];
        final id = '${group['id']}';
        var result = const NodeLatency.timeout();
        try {
          final rawConfig = await _loadNodeConfig(id);
          final endpoint = _nodeEndpoint(rawConfig);
          if (endpoint == null) throw const FormatException('节点地址无效');
          final address = await _ipv4Address(endpoint.host);
          if (address == null) throw const SocketException('No IPv4 address');
          final stopwatch = Stopwatch()..start();
          final socket = await Socket.connect(
            address,
            endpoint.port,
            timeout: const Duration(seconds: 2),
          );
          stopwatch.stop();
          socket.destroy();
          result = NodeLatency.ok(
            stopwatch.elapsedMilliseconds < 1
                ? 1
                : stopwatch.elapsedMilliseconds,
          );
        } catch (_) {
          result = const NodeLatency.timeout();
        } finally {
          if (generation == _nodeProbeGeneration) {
            nodeLatencies[id] = result;
            if (!_shuttingDown) notifyListeners();
          }
        }
      }
    }

    final workerCount = pending.length < 4 ? pending.length : 4;
    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    if (generation == _nodeProbeGeneration) {
      var changed = false;
      for (final id in ids) {
        if (nodeLatencies[id]?.status == NodeLatencyStatus.testing) {
          nodeLatencies[id] = const NodeLatency.timeout();
          changed = true;
        }
      }
      if (changed && !_shuttingDown) notifyListeners();
    }
  }

  Future<InternetAddress?> _ipv4Address(String host) async {
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      return literal.type == InternetAddressType.IPv4 ? literal : null;
    }
    try {
      final addresses = await InternetAddress.lookup(
        host,
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(seconds: 2));
      for (final address in addresses) {
        if (address.type == InternetAddressType.IPv4) return address;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  _NodeEndpoint? _nodeEndpoint(String rawConfig) {
    dynamic decoded;
    try {
      decoded = jsonDecode(rawConfig);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final outbounds = decoded['outbounds'];
    if (outbounds is! List) return null;
    for (final raw in outbounds) {
      if (raw is! Map) continue;
      final outbound = Map<String, dynamic>.from(raw);
      final type = '${outbound['protocol'] ?? outbound['type'] ?? ''}';
      final directEndpoint = _parseEndpoint(outbound);
      if (directEndpoint != null && type != 'direct' && type != 'block') {
        return directEndpoint;
      }
      final settings = outbound['settings'];
      if (settings is! Map) continue;
      final settingMap = Map<String, dynamic>.from(settings);
      if (type == 'split-anytls') {
        final peerA = _parseEndpoint(settingMap['peer_a']);
        if (peerA != null) return peerA;
        final policy = settingMap['policy'];
        if (policy is Map && policy['peers'] is Map) {
          final peers = Map<String, dynamic>.from(policy['peers'] as Map);
          final peer = peers['peer_a'];
          if (peer is Map) {
            final endpoint = _parseEndpoint(peer['addr'] ?? peer);
            if (endpoint != null) return endpoint;
          }
        }
      }
      final endpoint = _parseEndpoint(settingMap);
      if (endpoint != null) return endpoint;
      final vnext = settingMap['vnext'];
      if (vnext is List && vnext.isNotEmpty) {
        final endpoint = _parseEndpoint(vnext.first);
        if (endpoint != null) return endpoint;
      }
      final servers = settingMap['servers'];
      if (servers is List && servers.isNotEmpty) {
        final endpoint = _parseEndpoint(servers.first);
        if (endpoint != null) return endpoint;
      }
    }
    return null;
  }

  _NodeEndpoint? _parseEndpoint(dynamic value) {
    if (value is String) {
      final address = value.trim();
      final ipv6Match = RegExp(r'^\[([^\]]+)\]:(\d+)$').firstMatch(address);
      if (ipv6Match != null) {
        final port = int.tryParse(ipv6Match.group(2) ?? '');
        if (port != null && port > 0 && port <= 65535) {
          return _NodeEndpoint(ipv6Match.group(1)!, port);
        }
      }
      final separator = address.lastIndexOf(':');
      if (separator > 0) {
        final host = address.substring(0, separator).trim();
        final port = int.tryParse(address.substring(separator + 1));
        if (host.isNotEmpty && port != null && port > 0 && port <= 65535) {
          return _NodeEndpoint(host, port);
        }
      }
    }
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final host =
          '${map['server'] ?? map['address'] ?? map['host'] ?? map['ip'] ?? ''}'
              .trim();
      final port = map['server_port'] ?? map['port'];
      final parsedPort = port is num ? port.toInt() : int.tryParse('$port');
      if (host.isNotEmpty &&
          parsedPort != null &&
          parsedPort > 0 &&
          parsedPort <= 65535) {
        return _NodeEndpoint(host, parsedPort);
      }
      for (final key in const ['addr', 'peer_a', 'server']) {
        final endpoint = _parseEndpoint(map[key]);
        if (endpoint != null) return endpoint;
      }
    }
    return null;
  }

  Future<void> refreshAccount() async {
    try {
      await _loadAccountAndGroups();
    } catch (error) {
      errorMessage = _readableError(error);
      notifyListeners();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> refreshUserInfo() async {
    final client = panel;
    if (client == null) throw StateError('请先登录黑曜加速器账号');
    final latest = await client.userInfo();
    account = <String, dynamic>{...account, ...latest};
    final email = latest['email']?.toString();
    if (email != null && email.isNotEmpty) accountEmail = email;
    notifyListeners();
    return latest;
  }

  void selectGroup(dynamic group) {
    final nextId = '${group['id']}';
    if (nextId == selectedGroupId) return;
    selectedGroupId = nextId;
    unawaited(_persistSelectedGroup(nextId));
    notifyListeners();
    _preparedNodeKey = null;
    if (connected) {
      unawaited(connect());
    } else {
      unawaited(_warmSelectedNode());
    }
  }

  Future<void> _persistSelectedGroup(String id) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_selectedGroupKey, id);
      await _writeSubscriptionCache();
    } catch (_) {
      // The selected node still applies for this session if persistence fails.
    }
  }

  Future<void> toggleConnection() async {
    if (connected) {
      await disconnect();
      return;
    }
    await connect();
  }

  Future<void> connect() {
    if (_shuttingDown) return Future<void>.value();
    final activeTask = _connectionTask;
    if (activeTask != null) return activeTask;
    final task = _connectCore();
    _connectionTask = task;
    return task.whenComplete(() {
      if (identical(_connectionTask, task)) _connectionTask = null;
    });
  }

  Future<void> _connectCore() async {
    final client = panel;
    if (client == null) throw StateError('请先登录黑曜加速器账号');
    if (selectedGroupId.isEmpty) throw StateError('请先刷新并选择一条线路');
    connecting = true;
    errorMessage = null;
    notifyListeners();
    try {
      final selectedId = selectedGroupId;
      final warmTask = _warmTask;
      if (warmTask != null) await warmTask;
      final config = await _loadNodeConfig(selectedId);
      if (selectedId != selectedGroupId) {
        throw StateError('所选线路已变更，请重新连接');
      }
      connected = false;
      connectedAt = null;
      notifyListeners();
      await engine.start(
        config,
        bypassHost: Uri.tryParse(client.originalBase)?.host ?? '',
        enableTun: tunEnabled,
        globalMode: globalMode,
        allowLan: allowLan,
      );
      _preparedNodeKey = '$selectedId|$globalMode|$allowLan|$tunEnabled';
      stats = await engine.getStats();
      connected = true;
      connectedAt = DateTime.now();
    } catch (error) {
      connected = false;
      connectedAt = null;
      errorMessage = _readableError(error);
      rethrow;
    } finally {
      connecting = false;
      if (!_shuttingDown) notifyListeners();
    }
  }

  Future<void> disconnect() async {
    connecting = true;
    notifyListeners();
    try {
      await engine.pause();
    } finally {
      connected = false;
      connecting = false;
      connectedAt = null;
      stats = const VpnStats();
      notifyListeners();
    }
  }

  Future<void> setTunEnabled(bool value) async {
    tunEnabled = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_tunKey, value);
    notifyListeners();
    if (connected) {
      await _restartCurrentConnection();
    } else {
      _preparedNodeKey = null;
      unawaited(_warmSelectedNode());
    }
  }

  Future<void> setAllowLan(bool value) async {
    allowLan = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_allowLanKey, value);
    notifyListeners();
    if (connected) {
      await _restartCurrentConnection();
    } else {
      _preparedNodeKey = null;
      unawaited(_warmSelectedNode());
    }
  }

  Future<void> setGlobalMode(bool value) async {
    globalMode = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_globalKey, value);
    notifyListeners();
    if (connected) {
      await _restartCurrentConnection();
    } else {
      _preparedNodeKey = null;
      unawaited(_warmSelectedNode());
    }
  }

  Future<void> setFailoverEnabled(bool value) async {
    failoverEnabled = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_failoverKey, value);
    notifyListeners();
  }

  Future<void> setScale(double value) async {
    scale = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setDouble(_scaleKey, value);
    notifyListeners();
  }

  Future<void> setLanguage(String value) async {
    language = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_languageKey, value);
    notifyListeners();
  }

  Future<void> _restartCurrentConnection() async {
    if (!connected) return;
    await connect();
  }

  Future<void> logout() async {
    try {
      await disconnect();
      await engine.stop();
    } catch (error) {
      debugPrint('[Heiyao] logout cleanup failed: $error');
    } finally {
      final currentPanel = panel;
      try {
        await currentPanel?.logout();
      } catch (error) {
        debugPrint('[Heiyao] logout token cleanup failed: $error');
      }
      try {
        await _subscriptionCache.clear();
      } catch (error) {
        debugPrint('[Heiyao] subscription cache cleanup failed: $error');
      }
      panel = null;
      groups = const <dynamic>[];
      nodeLatencies.clear();
      _nodeConfigCache.clear();
      _nodeConfigCacheAt.clear();
      _nodeConfigTasks.clear();
      _preparedNodeKey = null;
      _rawSubscriptionConfig = '';
      _subscriptionUpdatedAt = null;
      _nodeProbeGeneration++;
      account = const <String, dynamic>{};
      notices = const <PanelNotice>[];
      hasUnreadNotice = false;
      authenticated = false;
      accountEmail = '';
      selectedGroupId = '';
      errorMessage = null;
      notifyListeners();
    }
  }

  Duration get connectedDuration => connectedAt == null
      ? Duration.zero
      : DateTime.now().difference(connectedAt!);

  Future<void> _pollEngine() async {
    if (_shuttingDown) return;
    if (!connected) return;
    if (_polling || !engine.isRunning) {
      if (!connecting && !engine.isRunning) {
        final shouldFailover = failoverEnabled;
        final currentGroup = selectedGroupId;
        connected = false;
        connectedAt = null;
        stats = const VpnStats();
        notifyListeners();
        if (shouldFailover) unawaited(_tryFailover(currentGroup));
      }
      return;
    }
    _polling = true;
    try {
      final latest = await engine.getStats();
      if (_shuttingDown) return;
      if (latest.upBytes != stats.upBytes ||
          latest.downBytes != stats.downBytes ||
          latest.upTotalBytes != stats.upTotalBytes ||
          latest.downTotalBytes != stats.downTotalBytes ||
          latest.latencyMs != stats.latencyMs) {
        stats = latest;
        notifyListeners();
      }
    } catch (_) {
      // The UI keeps its last sample until the engine reports another one.
    } finally {
      _polling = false;
    }
  }

  Future<void> _tryFailover(String currentGroup) async {
    if (_shuttingDown ||
        _failoverInProgress ||
        groups.length < 2 ||
        panel == null) {
      return;
    }
    _failoverInProgress = true;
    try {
      final currentIndex = groups.indexWhere(
        (group) => '${group['id']}' == currentGroup,
      );
      for (var step = 1; step < groups.length + 1; step++) {
        if (_shuttingDown) return;
        final index = (currentIndex + step) % groups.length;
        final candidate = groups[index];
        selectedGroupId = '${candidate['id']}';
        notifyListeners();
        try {
          await connect();
          if (_shuttingDown) return;
          if (connected) return;
        } catch (_) {
          // Keep trying the next available group.
        }
      }
      errorMessage = '自动故障转移失败，请手动选择其他线路。';
      notifyListeners();
    } finally {
      _failoverInProgress = false;
    }
  }

  String _readableError(Object error) => userFacingError(error);

  /// Prevents new work and lets in-flight startup/connection work settle.
  /// The process owner can then stop the engine before cancelling polling.
  Future<void> quiesce() async {
    _shuttingDown = true;
    final initializationTask = _initializationTask;
    if (initializationTask != null) {
      try {
        await initializationTask;
      } catch (_) {
        // Continue shutdown even if startup recovery could not finish.
      }
    }
    final activeTask = _connectionTask;
    if (activeTask != null) {
      try {
        await activeTask;
      } catch (_) {
        // The app is closing; the engine is stopped immediately afterward.
      }
    }
  }

  /// Stops polling after the engine and its system proxy have been cleaned up.
  Future<void> shutdown() async {
    _shuttingDown = true;
    _statsTimer.cancel();
    await quiesce();
  }

  @override
  void dispose() {
    _statsTimer.cancel();
    super.dispose();
  }
}

class _NodeEndpoint {
  const _NodeEndpoint(this.host, this.port);

  final String host;
  final int port;
}
