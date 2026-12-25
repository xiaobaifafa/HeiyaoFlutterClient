import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import 'subscription_parser.dart';

class PanelSiteConfig {
  const PanelSiteConfig({
    this.isEmailVerify = false,
    this.isInviteForce = false,
    this.isRecaptcha = false,
    this.recaptchaType = '',
    this.recaptchaSiteKey = '',
    this.emailWhitelistSuffix = const <String>[],
    this.tosUrl = '',
    this.supportUrl = '',
  });

  final bool isEmailVerify;
  final bool isInviteForce;
  final bool isRecaptcha;
  final String recaptchaType;
  final String recaptchaSiteKey;
  final List<String> emailWhitelistSuffix;
  final String tosUrl;
  final String supportUrl;

  bool get usesTurnstile =>
      isRecaptcha &&
      (recaptchaSiteKey.startsWith('0x') ||
          recaptchaType.toLowerCase().contains('turnstile'));

  factory PanelSiteConfig.fromJson(Map<String, dynamic> json) {
    dynamic suffixes = json['email_whitelist_suffix'];
    if (suffixes is String) {
      try {
        suffixes = jsonDecode(suffixes);
      } on FormatException {
        suffixes = suffixes.split(',').map((value) => value.trim()).toList();
      }
    }
    return PanelSiteConfig(
      isEmailVerify: _asBool(json['is_email_verify']),
      isInviteForce: _asBool(json['is_invite_force']),
      isRecaptcha: _asBool(json['is_recaptcha']),
      recaptchaType: '${json['recaptcha_type'] ?? ''}',
      recaptchaSiteKey: _turnstileSiteKey(json),
      emailWhitelistSuffix: suffixes is List
          ? suffixes.map((value) => value.toString()).toList()
          : const <String>[],
      tosUrl: '${json['tos_url'] ?? ''}',
      supportUrl: '${json['support_url'] ?? json['kefu_url'] ?? ''}',
    );
  }

  static bool _asBool(dynamic value) =>
      value == true || value == 1 || value.toString() == '1';

  static String _turnstileSiteKey(Map<String, dynamic> json) {
    for (final field in const [
      'turnstile_site_key',
      'captcha_site_key',
      'recaptcha_site_key',
    ]) {
      final candidate = _cleanSiteKey(json[field]);
      if (candidate.startsWith('0x')) return candidate;
    }
    return '';
  }

  static String _cleanSiteKey(dynamic value) {
    if (value == null) return '';
    var key = value.toString().trim();
    while (key.length >= 2 &&
        ((key.startsWith('"') && key.endsWith('"')) ||
            (key.startsWith("'") && key.endsWith("'")))) {
      key = key.substring(1, key.length - 1).trim();
    }
    if (key.isEmpty || key.toLowerCase() == 'null') return '';
    return key;
  }
}

class PanelNotice {
  const PanelNotice({
    required this.id,
    required this.title,
    required this.content,
    required this.imageUrl,
    required this.tags,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String content;
  final String imageUrl;
  final List<String> tags;
  final DateTime? createdAt;

  factory PanelNotice.fromJson(Map<String, dynamic> json) => PanelNotice(
    id: '${json['id'] ?? ''}',
    title: '${json['title'] ?? ''}',
    content: '${json['content'] ?? ''}',
    imageUrl: '${json['img_url'] ?? ''}',
    tags: _noticeTags(json['tags']),
    createdAt: _noticeDate(json['created_at']),
  );
}

class NodeSubscriptionResult {
  const NodeSubscriptionResult({
    required this.nodes,
    required this.rawConfig,
    required this.fetchedAt,
    required this.partialFailure,
  });

  final List<Map<String, dynamic>> nodes;
  final String rawConfig;
  final DateTime fetchedAt;
  final bool partialFailure;
}

List<String> _noticeTags(dynamic value) {
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      value = value.split(RegExp(r'[,，|、]'));
    }
  }
  if (value is List) {
    return value
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }
  return const <String>[];
}

DateTime? _noticeDate(dynamic value) {
  if (value is num) {
    final timestamp = value.toInt();
    return DateTime.fromMillisecondsSinceEpoch(
      timestamp > 1000000000000 ? timestamp : timestamp * 1000,
    );
  }
  if (value is String) {
    final timestamp = int.tryParse(value);
    if (timestamp != null) return _noticeDate(timestamp);
    return DateTime.tryParse(value);
  }
  return null;
}

class PanelClient {
  PanelClient([String base = AppConfig.apiBase])
    : originalBase = base.trim(),
      dio = Dio(
        BaseOptions(
          baseUrl: normalize(base),
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 10),
          headers: const {'User-Agent': 'Mozilla/5.0 HeiyaoNetwork/1.0.0'},
        ),
      ) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) {
          if (error.response?.statusCode == 401) onUnauthorized?.call();
          handler.next(error);
        },
      ),
    );
  }

  static const _authKey = 'heiyao.panel.auth_data';
  static const _baseKey = 'heiyao.panel.base_url';
  static const _rememberedEmailKey = 'heiyao.panel.remembered_email';
  static const defaultBaseUrl = AppConfig.apiBase;

  final String originalBase;
  final Dio dio;
  String? authData;
  VoidCallback? onUnauthorized;

  static String normalize(String value) {
    final uri = Uri.parse(value.trim());
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    final apiPath = path.endsWith('/api/v1')
        ? '$path/'
        : '${path.isEmpty ? '' : path}/api/v1/';
    return uri.replace(path: apiPath).toString();
  }

  static Future<String?> rememberedBase() async =>
      (await SharedPreferences.getInstance()).getString(_baseKey);

  static Future<String?> rememberedEmail() async =>
      (await SharedPreferences.getInstance()).getString(_rememberedEmailKey);

  static Future<void> rememberEmail(String? email) async {
    final preferences = await SharedPreferences.getInstance();
    if (email == null || email.isEmpty) {
      await preferences.remove(_rememberedEmailKey);
    } else {
      await preferences.setString(_rememberedEmailKey, email.trim());
    }
  }

  Future<void> restoreToken() async {
    final preferences = await SharedPreferences.getInstance();
    authData = preferences.getString(_authKey);
  }

  Future<PanelSiteConfig> siteConfig() async {
    final response = await dio.get<dynamic>('guest/comm/config');
    final root = _dataMap(response.data);
    final payload = _payloadMap(response.data);
    const fields = <String>[
      'is_recaptcha',
      'recaptcha_type',
      'turnstile_site_key',
      'captcha_site_key',
      'recaptcha_site_key',
      'is_email_verify',
    ];
    final rawCaptchaFields = <String, dynamic>{};
    for (final field in fields) {
      if (root.containsKey(field)) {
        rawCaptchaFields['root.$field'] = root[field];
      }
      if (payload.containsKey(field)) rawCaptchaFields[field] = payload[field];
    }
    debugPrint(
      '[Heiyao] guest/comm/config captcha fields: '
      '${jsonEncode(rawCaptchaFields)}',
    );
    return PanelSiteConfig.fromJson(payload);
  }

  Future<String> login(String email, String password) async {
    final response = await dio.post<dynamic>(
      'passport/auth/login',
      data: {'email': email.trim(), 'password': password},
    );
    return _acceptAuth(response.data);
  }

  Future<String?> register({
    required String email,
    required String password,
    String inviteCode = '',
    String emailCode = '',
    String turnstileToken = '',
    String recaptchaData = '',
    bool useTurnstile = false,
  }) async {
    final normalizedTurnstileToken = turnstileToken.trim();
    if (useTurnstile && normalizedTurnstileToken.isEmpty) {
      throw const FormatException('请先完成 Cloudflare 安全验证');
    }
    final payload = <String, dynamic>{
      'email': email.trim(),
      'password': password,
      'invite_code': inviteCode.trim(),
      'email_code': emailCode.trim(),
    };
    if (useTurnstile) {
      payload['turnstile_token'] = normalizedTurnstileToken;
    } else if (recaptchaData.trim().isNotEmpty) {
      payload['recaptcha_data'] = recaptchaData.trim();
    }
    final response = await dio.post<dynamic>(
      'passport/auth/register',
      data: payload,
    );
    final token = _extractAuth(response.data);
    if (token != null && token.isNotEmpty) await _saveAuth(token);
    return token;
  }

  Future<void> sendEmailVerify(
    String email, {
    bool forPasswordReset = false,
    String recaptchaData = '',
  }) async {
    await dio.post<dynamic>(
      'passport/comm/sendEmailVerify',
      data: {
        'email': email.trim(),
        'isforget': forPasswordReset ? 1 : 0,
        'recaptcha_data': recaptchaData,
      },
    );
  }

  Future<void> forgetPassword({
    required String email,
    required String emailCode,
    required String newPassword,
  }) async {
    await dio.post<dynamic>(
      'passport/auth/forget',
      data: {
        'email': email.trim(),
        'email_code': emailCode.trim(),
        'password': newPassword,
      },
    );
  }

  Future<Map<String, dynamic>> userInfo() async {
    final response = await dio.get<dynamic>(
      'user/info',
      options: _authorizedOptions,
    );
    return _payloadMap(response.data);
  }

  Future<Map<String, dynamic>> getSubscribe() async {
    final response = await dio.get<dynamic>(
      'user/getSubscribe',
      options: _authorizedOptions,
    );
    return _payloadMap(response.data);
  }

  Future<List<Map<String, dynamic>>> plans() async {
    final response = await dio.get<dynamic>(
      'user/plan/fetch',
      options: _authorizedOptions,
    );
    return _payloadList(response.data);
  }

  Future<List<PanelNotice>> fetchNotices() async {
    final response = await dio.get<dynamic>(
      'user/notice/fetch',
      options: _authorizedOptions,
    );
    final notices = _payloadList(response.data)
        .map(PanelNotice.fromJson)
        .toList();
    notices.sort((left, right) {
      final leftTime = left.createdAt?.millisecondsSinceEpoch ?? 0;
      final rightTime = right.createdAt?.millisecondsSinceEpoch ?? 0;
      return rightTime.compareTo(leftTime);
    });
    return notices;
  }

  Future<List<Map<String, dynamic>>> orders() async {
    final response = await dio.get<dynamic>(
      'user/order/fetch',
      options: _authorizedOptions,
    );
    return _payloadList(response.data);
  }

  Future<Map<String, dynamic>> checkCoupon({
    required String code,
    required int planId,
    required String period,
  }) async {
    final response = await dio.post<dynamic>(
      'user/coupon/check',
      data: {'code': code.trim(), 'plan_id': planId, 'period': period},
      options: _authorizedOptions,
    );
    return _payloadMap(response.data);
  }

  Future<String> saveOrder({
    required int planId,
    required String period,
    String couponCode = '',
  }) async {
    final payload = <String, dynamic>{'plan_id': planId, 'period': period};
    if (couponCode.trim().isNotEmpty) {
      payload['coupon_code'] = couponCode.trim();
    }
    final response = await dio.post<dynamic>(
      'user/order/save',
      data: payload,
      options: _authorizedOptions,
    );
    final root = _dataMap(response.data);
    final data = root['data'];
    final tradeNo = data is Map
        ? (data['trade_no'] ?? data['tradeNo'])?.toString()
        : (data ?? root['trade_no'] ?? root['tradeNo'])?.toString();
    if (tradeNo == null || tradeNo.trim().isEmpty) {
      throw const FormatException('面板没有返回订单号');
    }
    return tradeNo.trim();
  }

  Future<List<Map<String, dynamic>>> paymentMethods() async {
    final response = await dio.get<dynamic>(
      'user/order/getPaymentMethod',
      options: _authorizedOptions,
    );
    return _payloadList(response.data);
  }

  Future<Map<String, dynamic>> checkoutOrder({
    required String tradeNo,
    required int methodId,
  }) async {
    final response = await dio.post<dynamic>(
      'user/order/checkout',
      data: {'trade_no': tradeNo, 'method': methodId},
      options: _authorizedOptions,
    );
    final root = _dataMap(response.data);
    final payload = root['data'];
    if (!root.containsKey('type') && payload is Map) {
      return _dataMap(payload);
    }
    return root;
  }

  Future<int> orderStatus(String tradeNo) async {
    final response = await dio.get<dynamic>(
      'user/order/check',
      queryParameters: {'trade_no': tradeNo},
      options: _authorizedOptions,
    );
    final root = _dataMap(response.data);
    final status = root['data'] ?? root['status'];
    if (status is num) return status.toInt();
    final parsed = int.tryParse('${status ?? ''}');
    if (parsed == null) throw const FormatException('面板没有返回订单状态');
    return parsed;
  }

  Future<void> cancelOrder(String tradeNo) async {
    await dio.post<dynamic>(
      'user/order/cancel',
      data: {'trade_no': tradeNo},
      options: _authorizedOptions,
    );
  }

  Future<void> transferToBalance(int transferAmountFen) async {
    await dio.post<dynamic>(
      'user/transfer',
      data: {'transfer_amount': transferAmountFen},
      options: _authorizedOptions,
    );
  }

  Future<List<Map<String, dynamic>>> trafficLog() async {
    final response = await dio.get<dynamic>(
      'user/stat/getTrafficLog',
      options: _authorizedOptions,
    );
    return _payloadList(response.data);
  }

  Future<Map<String, dynamic>> inviteInfo() async {
    final response = await dio.get<dynamic>(
      'user/invite/fetch',
      options: _authorizedOptions,
    );
    return _payloadMap(response.data);
  }

  Future<void> generateInviteCode() async {
    await dio.post<dynamic>('user/invite/save', options: _authorizedOptions);
  }

  Future<List<dynamic>> groups({Map<String, dynamic>? subscription}) async =>
      (await fetchNodes(subscription: subscription)).nodes;

  Future<NodeSubscriptionResult> fetchNodes({
    Map<String, dynamic>? subscription,
    bool subscriptionInfoAvailable = true,
  }) async {
    final combined = <Map<String, dynamic>>[];
    dynamic rawSplitResponse;
    var rawStandardSubscription = '';
    var partialFailure = !subscriptionInfoAvailable;
    try {
      final response = await dio.get<dynamic>(
        'user/split-anytls/groups',
        options: _authorizedOptions,
      );
      rawSplitResponse = response.data;
      final data = _payloadMap(response.data);
      final rawGroups = data['groups'];
      final splitGroups = rawGroups is List ? rawGroups : const <dynamic>[];
      debugPrint(
        '[Heiyao nodes] split-anytls groups raw=${splitGroups.length}',
      );
      for (final item in splitGroups) {
        if (item is Map) {
          final node = _dataMap(item);
          debugPrint(
            '[Heiyao nodes] split node ${node['name'] ?? node['id'] ?? 'unnamed'} '
            'protocol=${_nodeProtocol(node)}',
          );
          combined.add(node);
        } else {
          debugPrint('[Heiyao nodes] split node rejected: invalid entry type');
        }
      }
      debugPrint(
        '[Heiyao nodes] split-anytls groups retained=${combined.length}',
      );
    } catch (error) {
      // Some accounts only have regular subscriptions and do not expose the
      // custom split-anytls endpoint. Continue with the standard URL below.
      if (!_isOptionalEndpointMissing(error)) partialFailure = true;
      debugPrint('[Heiyao nodes] split-anytls groups unavailable: $error');
    }

    final subscriptionInfo =
        subscription ??
        await getSubscribe().catchError((_) => <String, dynamic>{});
    final url = _subscriptionUrl(subscriptionInfo);
    if (url == null) {
      debugPrint('[Heiyao nodes] standard subscription URL not present');
      if (subscriptionInfo.isNotEmpty) partialFailure = true;
    } else {
      try {
        final response = await dio.get<dynamic>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            headers: const {'Accept': '*/*'},
          ),
        );
        final content = response.data is String
            ? response.data as String
            : jsonEncode(response.data);
        rawStandardSubscription = content;
        final parsed = SubscriptionParser.parse(content);
        debugPrint(
          '[Heiyao nodes] standard subscription raw=${parsed.rawCount}, '
          'supported=${parsed.nodes.length}, rejected=${parsed.rejected.length}',
        );
        if (parsed.nodes.isEmpty && parsed.rawCount > 0) {
          partialFailure = true;
        }
        for (final node in parsed.nodes) {
          debugPrint(
            '[Heiyao nodes] subscription node ${node['name']} '
            'protocol=${node['protocol']}',
          );
          combined.add(node);
        }
        for (final reason in parsed.rejected) {
          debugPrint('[Heiyao nodes] subscription entry skipped: $reason');
        }
      } catch (error) {
        partialFailure = true;
        debugPrint('[Heiyao nodes] standard subscription fetch failed: $error');
      }
    }

    final unique = <String, Map<String, dynamic>>{};
    for (final node in combined) {
      final id = '${node['id'] ?? ''}'.trim();
      final fallback = '${node['name'] ?? ''}|${_nodeProtocol(node)}';
      unique.putIfAbsent(id.isEmpty ? fallback : id, () => node);
    }
    debugPrint(
      '[Heiyao nodes] total returned=${combined.length}, after dedupe=${unique.length}',
    );
    final splitAndStandard = <String, dynamic>{
      'split_anytls_response': rawSplitResponse,
      if (rawStandardSubscription.isNotEmpty)
        'standard_subscription': rawStandardSubscription,
    };
    return NodeSubscriptionResult(
      nodes: unique.values.toList(growable: false),
      rawConfig: jsonEncode(splitAndStandard),
      fetchedAt: DateTime.now(),
      partialFailure: partialFailure,
    );
  }

  bool _isOptionalEndpointMissing(Object error) =>
      error is DioException &&
      (error.response?.statusCode == 404 || error.response?.statusCode == 405);

  String? _subscriptionUrl(Map<String, dynamic> subscription) {
    for (final key in const [
      'subscribe_url',
      'subscription_url',
      'subscribeUrl',
      'subscriptionUrl',
    ]) {
      final value = subscription[key]?.toString().trim() ?? '';
      if (value.isNotEmpty && value.toLowerCase() != 'null') {
        try {
          final resolved = Uri.parse(originalBase).resolve(value);
          if ((resolved.scheme == 'https' || resolved.scheme == 'http') &&
              resolved.host.isNotEmpty) {
            return resolved.toString();
          }
        } on FormatException {
          debugPrint('[Heiyao nodes] invalid subscription URL ignored');
        }
      }
    }
    return null;
  }

  String _nodeProtocol(Map<String, dynamic> node) {
    final outbound = node['outbound'];
    if (outbound is Map && outbound['type'] != null) {
      return '${outbound['type']}';
    }
    return '${node['protocol'] ?? node['type'] ?? 'unknown'}';
  }

  Future<String> configForGroup(Map<String, dynamic> group) async {
    if (group['source'] == 'subscription' && group['outbound'] is Map) {
      final outbound = _dataMap(group['outbound']);
      outbound['tag'] = 'split-proxy';
      return jsonEncode(<String, dynamic>{
        'log': <String, dynamic>{'level': 'warn'},
        'outbounds': <Map<String, dynamic>>[outbound],
      });
    }
    return config('${group['id'] ?? ''}');
  }

  Future<String> config(String id) async {
    final response = await dio.get<dynamic>(
      'user/split-anytls/groups/${Uri.encodeComponent(id)}/xray-config',
      queryParameters: {
        'socks_port': 10808,
        'http_port': 10809,
        'loglevel': 'warning',
      },
      options: _authorizedOptions,
    );
    final data = _payloadMap(response.data);
    final config = data['xray_config'];
    if (config is String) return config;
    if (config is Map || config is List) return jsonEncode(config);
    throw const FormatException('面板没有返回可用的节点配置');
  }

  Future<void> logout() async {
    authData = null;
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_authKey);
  }

  Options get _authorizedOptions =>
      Options(headers: {'Authorization': authData ?? ''});

  Future<String> _acceptAuth(dynamic body) async {
    final token = _extractAuth(body);
    if (token == null || token.isEmpty) {
      throw StateError(_message(body, '登录响应缺少 auth_data'));
    }
    await _saveAuth(token);
    return token;
  }

  Future<void> _saveAuth(String token) async {
    authData = token;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_authKey, token);
    await preferences.setString(_baseKey, originalBase);
  }

  String? _extractAuth(dynamic body) {
    final root = _dataMap(body);
    final data = _dataMap(root['data']);
    final token = (data['auth_data'] ?? root['auth_data'])?.toString();
    return token == null || token.isEmpty ? null : token;
  }

  String _message(dynamic body, String fallback) {
    final root = _dataMap(body);
    final message = root['message'] ?? root['msg'];
    return message?.toString().trim().isNotEmpty == true
        ? message.toString()
        : fallback;
  }

  static Map<String, dynamic> _dataMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    return <String, dynamic>{};
  }

  static Map<String, dynamic> _payloadMap(dynamic value) {
    final root = _dataMap(value);
    final payload = root['data'];
    return payload is Map ? _dataMap(payload) : root;
  }

  static List<Map<String, dynamic>> _payloadList(dynamic value) {
    var payload = value;
    for (var depth = 0; depth < 4; depth++) {
      if (payload is List) {
        return payload.whereType<Map>().map(_dataMap).toList();
      }
      if (payload is! Map) return const <Map<String, dynamic>>[];
      final map = _dataMap(payload);
      final next =
          map['data'] ??
          map['plans'] ??
          map['orders'] ??
          map['records'] ??
          map['list'] ??
          map['items'];
      if (next == null || identical(next, payload)) {
        return const <Map<String, dynamic>>[];
      }
      payload = next;
    }
    return const <Map<String, dynamic>>[];
  }
}
