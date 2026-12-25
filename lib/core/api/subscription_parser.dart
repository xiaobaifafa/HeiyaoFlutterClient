import 'dart:convert';

import 'package:yaml/yaml.dart';

class SubscriptionParseResult {
  const SubscriptionParseResult({
    required this.rawCount,
    required this.nodes,
    required this.rejected,
  });

  final int rawCount;
  final List<Map<String, dynamic>> nodes;
  final List<String> rejected;
}

/// Parses the common formats served by Xboard subscription URLs and converts
/// supported proxy entries into sing-box outbound objects.
class SubscriptionParser {
  static const _protocols = <String>{
    'vless',
    'vmess',
    'trojan',
    'shadowsocks',
    'anytls',
    'hysteria2',
  };

  static SubscriptionParseResult parse(String content) {
    return _parse(content.trim(), 0);
  }

  static SubscriptionParseResult _parse(String text, int depth) {
    if (text.isEmpty || depth > 3) {
      return const SubscriptionParseResult(
        rawCount: 0,
        nodes: <Map<String, dynamic>>[],
        rejected: <String>[],
      );
    }

    dynamic jsonValue;
    try {
      jsonValue = jsonDecode(text);
    } on FormatException {
      jsonValue = null;
    }
    if (jsonValue is Map || jsonValue is List) {
      if (jsonValue is Map && jsonValue['data'] is String) {
        final nested = _parse('${jsonValue['data']}', depth + 1);
        if (nested.rawCount > 0) return nested;
      }
      final result = _collect(jsonValue);
      if (result.rawCount > 0) return result;
    }

    try {
      final yamlValue = _toPlain(loadYaml(text));
      if (yamlValue is Map || yamlValue is List) {
        final result = _collect(yamlValue);
        if (result.rawCount > 0) return result;
      }
    } catch (_) {
      // URI subscriptions are not YAML documents.
    }

    final linkLines = text
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (linkLines.any(_hasAnyScheme)) {
      final nodes = <Map<String, dynamic>>[];
      final rejected = <String>[];
      for (final line in linkLines) {
        final node = _safeParseLink(line);
        if (node == null) {
          rejected.add(_safeProtocolDescription(line));
        } else {
          nodes.add(node);
        }
      }
      return SubscriptionParseResult(
        rawCount: linkLines.length,
        nodes: nodes,
        rejected: rejected,
      );
    }

    final decoded = _decodeBase64(text);
    if (decoded != null && decoded != text) return _parse(decoded, depth + 1);
    return SubscriptionParseResult(
      rawCount: linkLines.length,
      nodes: const <Map<String, dynamic>>[],
      rejected: linkLines.isEmpty ? const <String>[] : <String>['无法识别订阅内容格式'],
    );
  }

  static SubscriptionParseResult _collect(dynamic value) {
    final nodes = <Map<String, dynamic>>[];
    final rejected = <String>[];
    var rawCount = 0;

    void visit(dynamic current, [int depth = 0]) {
      if (depth > 5 || current == null) return;
      if (current is List) {
        rawCount += current.length;
        for (final item in current) {
          if (item is Map) {
            final node = _safeNormalizeNode(_stringMap(item));
            if (node != null) {
              nodes.add(node);
            } else {
              rejected.add(_mapProtocolDescription(item));
            }
          } else if (item is String) {
            final node = _safeParseLink(item.trim());
            if (node != null) {
              nodes.add(node);
            } else if (item.trim().isNotEmpty) {
              rejected.add(_safeProtocolDescription(item));
            }
          }
        }
        return;
      }
      if (current is! Map) return;
      final map = _stringMap(current);
      for (final key in const [
        'proxies',
        'nodes',
        'servers',
        'groups',
        'outbounds',
        'items',
        'list',
        'data',
      ]) {
        if (map.containsKey(key)) {
          final nested = map[key];
          if (nested is List || nested is Map) visit(nested, depth + 1);
        }
      }
      if (map['outbound'] is Map || _looksLikeNode(map)) {
        rawCount++;
        final node = _safeNormalizeNode(map);
        if (node != null) {
          nodes.add(node);
        } else {
          rejected.add(_mapProtocolDescription(map));
        }
      }
    }

    visit(value);
    final unique = <String, Map<String, dynamic>>{};
    for (final node in nodes) {
      unique.putIfAbsent('${node['id']}', () => node);
    }
    return SubscriptionParseResult(
      rawCount: rawCount,
      nodes: unique.values.toList(growable: false),
      rejected: rejected,
    );
  }

  static Map<String, dynamic>? _xrayOutbound(Map<String, dynamic> input) {
    final protocol = _normalizeProtocol('${input['protocol'] ?? ''}');
    final settings = input['settings'];
    if (protocol == null || settings is! Map) return null;
    final settingMap = _stringMap(settings);
    Map<String, dynamic>? serverInfo;
    Map<String, dynamic>? userInfo;
    if (protocol == 'vless' || protocol == 'vmess') {
      final vnext = settingMap['vnext'];
      if (vnext is List && vnext.isNotEmpty && vnext.first is Map) {
        serverInfo = _stringMap(vnext.first);
        final users = serverInfo['users'];
        if (users is List && users.isNotEmpty && users.first is Map) {
          userInfo = _stringMap(users.first);
        }
      }
    } else {
      final servers = settingMap['servers'];
      if (servers is List && servers.isNotEmpty && servers.first is Map) {
        serverInfo = _stringMap(servers.first);
      }
    }
    if (serverInfo == null) return null;
    final stream = input['streamSettings'] is Map
        ? _stringMap(input['streamSettings'])
        : <String, dynamic>{};
    final tlsSettings = stream['tlsSettings'] is Map
        ? _stringMap(stream['tlsSettings'])
        : <String, dynamic>{};
    final realitySettings = stream['realitySettings'] is Map
        ? _stringMap(stream['realitySettings'])
        : <String, dynamic>{};
    final node = <String, dynamic>{
      'name': input['remark'] ?? input['name'] ?? protocol.toUpperCase(),
      'server': serverInfo['address'],
      'port': serverInfo['port'],
      'uuid': userInfo?['id'],
      'password': serverInfo['password'],
      'method': serverInfo['method'],
      'alterId': userInfo?['alterId'],
      'security': userInfo?['security'] ?? tlsSettings['security'],
      'flow': userInfo?['flow'],
      'network': stream['network'],
      'tls': stream['security'] == 'tls' || stream['security'] == 'reality',
      'sni': tlsSettings['serverName'] ?? realitySettings['serverName'],
      'fp': realitySettings['fingerprint'] ?? tlsSettings['fingerprint'],
      'allowInsecure': tlsSettings['allowInsecure'],
      'alpn': tlsSettings['alpn'],
      'public-key': realitySettings['publicKey'],
      'short-id': realitySettings['shortId'],
    };
    if (stream['wsSettings'] is Map) {
      final ws = _stringMap(stream['wsSettings']);
      final headers = ws['headers'] is Map ? _stringMap(ws['headers']) : {};
      node['ws-opts'] = <String, dynamic>{
        'path': ws['path'],
        'headers': headers,
      };
    }
    if (stream['grpcSettings'] is Map) {
      node['grpc-opts'] = <String, dynamic>{
        'grpc-service-name': _stringMap(stream['grpcSettings'])['serviceName'],
      };
    }
    return _fromNodeFields(node, protocol);
  }

  static Map<String, dynamic>? _parseLink(String link) {
    final vmessPrefix = RegExp(r'^vmess://', caseSensitive: false);
    if (vmessPrefix.hasMatch(link)) {
      final encoded = link.substring(link.indexOf('://') + 3).trim();
      final decoded = _decodeBase64(encoded);
      if (decoded == null) return null;
      try {
        return _fromNodeFields(_stringMap(jsonDecode(decoded)), 'vmess');
      } catch (_) {
        return null;
      }
    }

    final ssPrefix = RegExp(r'^ss://', caseSensitive: false);
    if (ssPrefix.hasMatch(link)) return _parseShadowsocks(link);

    Uri uri;
    try {
      uri = Uri.parse(link);
    } on FormatException {
      return null;
    }
    final protocol = _normalizeProtocol(uri.scheme);
    if (protocol == null || uri.host.isEmpty || uri.port <= 0) return null;
    final query = uri.queryParameters;
    final rawUser = Uri.decodeComponent(uri.userInfo);
    final values = <String, dynamic>{
      'name': uri.hasFragment ? Uri.decodeComponent(uri.fragment) : protocol,
      'server': uri.host,
      'port': uri.port,
      'uuid': rawUser,
      'password': rawUser,
      'method': query['method'],
      'flow': query['flow'],
      'security': query['security'],
      'tls':
          query['security'] == 'tls' ||
          query['security'] == 'reality' ||
          protocol == 'trojan' ||
          protocol == 'anytls' ||
          protocol == 'hysteria2',
      'sni': query['sni'] ?? query['serverName'],
      'fp': query['fp'],
      'allowInsecure': query['allowInsecure'] ?? query['insecure'],
      'alpn': query['alpn']?.split(','),
      'public-key': query['pbk'] ?? query['publicKey'],
      'short-id': query['sid'] ?? query['shortId'],
      'network': query['type'] ?? query['network'],
      'path': query['path'],
      'host': query['host'],
      'service-name': query['serviceName'],
      'obfs': query['obfs'],
      'obfs-password': query['obfs-password'] ?? query['obfsPassword'],
    };
    if (protocol == 'vmess') {
      values['uuid'] = rawUser;
      values['alterId'] = query['aid'];
    }
    return _fromNodeFields(values, protocol);
  }

  static Map<String, dynamic>? _safeParseLink(String link) {
    try {
      return _parseLink(link);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _safeNormalizeNode(Map<String, dynamic> node) {
    try {
      return _normalizeNode(node);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _parseShadowsocks(String link) {
    final uri = Uri.tryParse(link);
    if (uri == null) return null;
    String? method;
    String? password;
    String host = uri.host;
    var port = uri.port;
    final userInfo = Uri.decodeComponent(uri.userInfo);
    if (userInfo.isNotEmpty) {
      final separator = userInfo.indexOf(':');
      if (separator > 0) {
        method = userInfo.substring(0, separator);
        password = userInfo.substring(separator + 1);
      } else {
        final decoded = _decodeBase64(userInfo);
        if (decoded != null) {
          final at = decoded.lastIndexOf('@');
          final credentials = at >= 0 ? decoded.substring(0, at) : decoded;
          if (at >= 0) {
            final endpoint = Uri.tryParse('ss://${decoded.substring(at + 1)}');
            host = endpoint?.host ?? host;
            port = endpoint?.port ?? port;
          }
          final split = credentials.indexOf(':');
          if (split > 0) {
            method = credentials.substring(0, split);
            password = credentials.substring(split + 1);
          }
        }
      }
    }
    if (host.isEmpty || port <= 0 || method == null || password == null) {
      final encoded = link
          .substring(link.indexOf('://') + 3)
          .split('#')
          .first
          .split('?')
          .first;
      final decoded = _decodeBase64(Uri.decodeComponent(encoded));
      if (decoded != null) {
        final at = decoded.lastIndexOf('@');
        final credentials = at >= 0 ? decoded.substring(0, at) : decoded;
        if (at >= 0) {
          final endpoint = Uri.tryParse('ss://${decoded.substring(at + 1)}');
          host = endpoint?.host ?? host;
          port = endpoint?.port ?? port;
        }
        final separator = credentials.indexOf(':');
        if (separator > 0) {
          method = credentials.substring(0, separator);
          password = credentials.substring(separator + 1);
        }
      }
    }
    if (host.isEmpty || port <= 0 || method == null || password == null) {
      return null;
    }
    return _fromNodeFields(<String, dynamic>{
      'name': uri.hasFragment
          ? Uri.decodeComponent(uri.fragment)
          : 'Shadowsocks',
      'server': host,
      'port': port,
      'method': method,
      'password': password,
    }, 'shadowsocks');
  }

  static Map<String, dynamic>? _fromNodeFields(
    Map<String, dynamic> values,
    String rawProtocol,
  ) {
    final protocol = _normalizeProtocol(rawProtocol);
    if (protocol == null) return null;
    final server = '${values['server'] ?? values['add'] ?? ''}'.trim();
    final port = _intValue(values['port'] ?? values['server_port']);
    if (server.isEmpty || port == null || port <= 0 || port > 65535) {
      return null;
    }

    final outbound = <String, dynamic>{
      'type': protocol,
      'server': server,
      'server_port': port,
    };
    final uuid = values['uuid'] ?? values['user_id'];
    final password = values['password'] ?? values['auth'];
    switch (protocol) {
      case 'vless':
        if ('$uuid'.trim().isEmpty || '$uuid' == 'null') return null;
        outbound['uuid'] = '$uuid'.trim();
        if ('${values['flow'] ?? ''}'.trim().isNotEmpty) {
          outbound['flow'] = '${values['flow']}'.trim();
        }
        break;
      case 'vmess':
        if ('$uuid'.trim().isEmpty || '$uuid' == 'null') return null;
        outbound['uuid'] = '$uuid'.trim();
        outbound['alter_id'] =
            _intValue(values['alterId'] ?? values['aid']) ?? 0;
        outbound['security'] =
            '${values['cipher'] ?? values['security'] ?? 'auto'}';
        break;
      case 'trojan':
      case 'anytls':
      case 'hysteria2':
        if ('$password'.trim().isEmpty || '$password' == 'null') return null;
        outbound['password'] = '$password'.trim();
        break;
      case 'shadowsocks':
        final method = '${values['method'] ?? values['cipher'] ?? ''}'.trim();
        if (method.isEmpty ||
            '$password'.trim().isEmpty ||
            '$password' == 'null') {
          return null;
        }
        outbound['method'] = method;
        outbound['password'] = '$password'.trim();
        break;
    }

    final transport = _transport(values);
    if (transport != null) outbound['transport'] = transport;
    final tls = _tls(values, protocol);
    if (tls != null) outbound['tls'] = tls;
    if (protocol == 'hysteria2' && '${values['obfs'] ?? ''}'.isNotEmpty) {
      outbound['obfs'] = <String, dynamic>{
        'type': '${values['obfs']}',
        if ('${values['obfs-password'] ?? ''}'.isNotEmpty)
          'password': '${values['obfs-password']}',
      };
    }
    return _makeNode(values, protocol, outbound);
  }

  static Map<String, dynamic>? _fromClashNode(Map<String, dynamic> node) {
    final protocol = _normalizeProtocol('${node['type'] ?? ''}');
    if (protocol == null) return null;
    return _fromNodeFields(node, protocol);
  }

  static Map<String, dynamic>? _normalizeNode(Map<String, dynamic> input) {
    for (final key in const ['uri', 'link', 'share_link']) {
      final link = input[key]?.toString().trim() ?? '';
      if (link.isEmpty || !_hasSupportedScheme(link)) continue;
      final parsed = _parseLink(link);
      if (parsed != null) {
        if (input['id'] != null) parsed['id'] = '${input['id']}';
        if (input['name'] != null) parsed['name'] = '${input['name']}';
        return parsed;
      }
    }
    final nestedOutbound = input['outbound'];
    if (nestedOutbound is Map) {
      final outbound = _stringMap(nestedOutbound);
      final type = _normalizeProtocol('${outbound['type'] ?? ''}');
      final port = _intValue(outbound['server_port'] ?? outbound['port']);
      if (type != null &&
          '${outbound['server'] ?? ''}'.trim().isNotEmpty &&
          port != null &&
          port > 0 &&
          port <= 65535) {
        outbound['server_port'] = port;
        outbound.remove('port');
        outbound['type'] = type;
        return _makeNode(input, type, outbound);
      }
    }

    final rawType = '${input['protocol'] ?? input['type'] ?? ''}'.trim();
    final type = _normalizeProtocol(rawType);
    if (type == null) {
      final xray = _xrayOutbound(input);
      if (xray == null) return null;
      return xray;
    }
    if (input['settings'] is Map) {
      final xray = _xrayOutbound(input);
      if (xray != null) return xray;
    }
    if (input['server_port'] != null &&
        (input['tls'] is Map || input['transport'] is Map)) {
      final outbound = <String, dynamic>{
        ...input,
        'type': type,
        'server_port': _intValue(input['server_port']),
      };
      for (final key in const ['id', 'name', 'remark', 'tags', 'protocol']) {
        outbound.remove(key);
      }
      return _makeNode(input, type, outbound);
    }
    return _fromClashNode(input);
  }

  static Map<String, dynamic> _makeNode(
    Map<String, dynamic> source,
    String protocol,
    Map<String, dynamic> outbound,
  ) {
    final server = '${outbound['server'] ?? ''}';
    final port = '${outbound['server_port'] ?? outbound['port'] ?? ''}';
    final name =
        '${source['name'] ?? source['remark'] ?? '$protocol $server:$port'}';
    final suppliedId = '${source['id'] ?? ''}'.trim();
    final stable = base64Url
        .encode(utf8.encode('$protocol|$server|$port|$name'))
        .replaceAll('=', '');
    final tags = source['tags'];
    return <String, dynamic>{
      'id': suppliedId.isEmpty ? 'sub-$stable' : suppliedId,
      'name': name,
      'protocol': protocol.toUpperCase(),
      'tags': tags is List && tags.isNotEmpty
          ? tags
          : <String>[protocol.toUpperCase()],
      'source': 'subscription',
      'outbound': <String, dynamic>{...outbound, 'tag': 'split-proxy'},
    };
  }

  static Map<String, dynamic>? _transport(Map<String, dynamic> values) {
    final network = '${values['network'] ?? values['net'] ?? ''}'.toLowerCase();
    if (network == 'ws' || network == 'websocket') {
      final wsOptions = values['ws-opts'] is Map
          ? _stringMap(values['ws-opts'])
          : <String, dynamic>{};
      final headers = wsOptions['headers'] is Map
          ? _stringMap(wsOptions['headers'])
          : <String, dynamic>{};
      final host =
          '${values['host'] ?? headers['Host'] ?? headers['host'] ?? ''}';
      return <String, dynamic>{
        'type': 'ws',
        'path': '${values['path'] ?? wsOptions['path'] ?? '/'}',
        if (host.isNotEmpty) 'headers': <String, dynamic>{'Host': host},
      };
    }
    if (network == 'grpc') {
      final grpc = values['grpc-opts'] is Map
          ? _stringMap(values['grpc-opts'])
          : <String, dynamic>{};
      return <String, dynamic>{
        'type': 'grpc',
        'service_name':
            '${values['service-name'] ?? values['serviceName'] ?? grpc['grpc-service-name'] ?? ''}',
      };
    }
    if (network == 'http' || network == 'httpupgrade') {
      return <String, dynamic>{
        'type': network,
        'path': '${values['path'] ?? '/'}',
        if ('${values['host'] ?? ''}'.isNotEmpty)
          'host': <String>['${values['host']}'],
      };
    }
    return null;
  }

  static Map<String, dynamic>? _tls(
    Map<String, dynamic> values,
    String protocol,
  ) {
    final security = '${values['security'] ?? ''}'.toLowerCase();
    final enabled =
        _boolValue(values['tls']) ||
        security == 'tls' ||
        security == 'reality' ||
        protocol == 'trojan' ||
        protocol == 'anytls' ||
        protocol == 'hysteria2';
    if (!enabled) return null;
    final sni =
        '${values['sni'] ?? values['servername'] ?? values['serverName'] ?? values['server'] ?? ''}';
    final fp = '${values['fp'] ?? values['client-fingerprint'] ?? ''}'.trim();
    final realityOptions = values['reality-opts'] is Map
        ? _stringMap(values['reality-opts'])
        : <String, dynamic>{};
    final publicKey =
        '${values['public-key'] ?? values['pbk'] ?? realityOptions['public-key'] ?? realityOptions['publicKey'] ?? ''}'
            .trim();
    final shortId =
        '${values['short-id'] ?? values['sid'] ?? realityOptions['short-id'] ?? realityOptions['shortId'] ?? ''}'
            .trim();
    final reality = security == 'reality' || publicKey.isNotEmpty;
    final alpn = values['alpn'];
    return <String, dynamic>{
      'enabled': true,
      if (sni.isNotEmpty) 'server_name': sni,
      'insecure': _boolValue(
        values['allowInsecure'] ??
            values['skip-cert-verify'] ??
            values['insecure'],
      ),
      if (alpn is List && alpn.isNotEmpty) 'alpn': alpn,
      if (fp.isNotEmpty)
        'utls': <String, dynamic>{'enabled': true, 'fingerprint': fp},
      if (reality)
        'reality': <String, dynamic>{
          'enabled': true,
          'public_key': publicKey,
          if (shortId.isNotEmpty) 'short_id': shortId,
        },
    };
  }

  static String? _normalizeProtocol(String value) {
    final protocol = value.trim().toLowerCase().replaceAll('_', '-');
    final normalized = switch (protocol) {
      'ss' || 'shadowsocks' => 'shadowsocks',
      'hy2' || 'hysteria2' || 'hysteria-2' => 'hysteria2',
      'vless' => 'vless',
      'vmess' => 'vmess',
      'trojan' => 'trojan',
      'anytls' || 'any-tls' => 'anytls',
      _ => null,
    };
    return normalized != null && _protocols.contains(normalized)
        ? normalized
        : null;
  }

  static bool _looksLikeNode(Map<String, dynamic> map) =>
      map.containsKey('protocol') ||
      (map.containsKey('type') &&
          (map.containsKey('server') ||
              map.containsKey('server_port') ||
              map.containsKey('settings'))) ||
      map.keys.any(const {'uri', 'link', 'share_link'}.contains);

  static bool _hasSupportedScheme(String value) => RegExp(
    r'^(vless|vmess|trojan|ss|shadowsocks|anytls|hysteria2|hy2)://',
    caseSensitive: false,
  ).hasMatch(value);

  static bool _hasAnyScheme(String value) =>
      RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(value);

  static String? _decodeBase64(String value) {
    final normalized = value.replaceAll(RegExp(r'\s+'), '');
    if (normalized.isEmpty) return null;
    for (final codec in <Base64Codec>[base64, base64Url]) {
      try {
        final bytes = codec.decode(codec.normalize(normalized));
        final decoded = utf8.decode(bytes);
        if (decoded.trim().isNotEmpty) return decoded.trim();
      } catch (_) {
        // Try the URL-safe alphabet or report an unrecognized input.
      }
    }
    return null;
  }

  static dynamic _toPlain(dynamic value) {
    if (value is YamlMap) {
      return value.map((key, item) => MapEntry('$key', _toPlain(item)));
    }
    if (value is YamlList) return value.map(_toPlain).toList();
    return value;
  }

  static Map<String, dynamic> _stringMap(dynamic value) {
    if (value is Map<String, dynamic>) return Map<String, dynamic>.from(value);
    if (value is Map) {
      return value.map((key, item) => MapEntry('$key', item));
    }
    return <String, dynamic>{};
  }

  static int? _intValue(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}');
  }

  static bool _boolValue(dynamic value) =>
      value == true ||
      value == 1 ||
      '${value ?? ''}'.toLowerCase() == 'true' ||
      '${value ?? ''}' == '1';

  static String _mapProtocolDescription(dynamic value) {
    final map = _stringMap(value);
    return '${map['name'] ?? map['remark'] ?? 'unnamed'}: '
        '${map['protocol'] ?? map['type'] ?? 'unknown'}';
  }

  static String _safeProtocolDescription(String value) {
    final scheme = Uri.tryParse(value)?.scheme;
    return 'unknown subscription entry (${scheme?.isEmpty == false ? scheme : 'no scheme'})';
  }
}
