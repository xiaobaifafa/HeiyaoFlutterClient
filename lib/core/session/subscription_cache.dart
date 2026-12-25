import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class SubscriptionCacheSnapshot {
  const SubscriptionCacheSnapshot({
    required this.accountId,
    required this.rawConfig,
    required this.nodes,
    required this.selectedNodeId,
    required this.updatedAt,
  });

  final String accountId;
  final String rawConfig;
  final List<Map<String, dynamic>> nodes;
  final String selectedNodeId;
  final DateTime updatedAt;
}

class SubscriptionCacheStore {
  static const _fileName = 'subscription_cache.json';

  Future<File> _cacheFile() async {
    final supportDirectory = await getApplicationSupportDirectory();
    final appDirectory = Directory(
      '${supportDirectory.path}${Platform.pathSeparator}HeiyaoNetwork',
    );
    await appDirectory.create(recursive: true);
    return File('${appDirectory.path}${Platform.pathSeparator}$_fileName');
  }

  Future<SubscriptionCacheSnapshot?> read() async {
    final file = await _cacheFile();
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) throw const FormatException('缓存格式无效');
      final accountId = _normalizeAccount(decoded['account_id']);
      final rawNodes = decoded['nodes'];
      if (accountId.isEmpty || rawNodes is! List) {
        throw const FormatException('缓存字段缺失');
      }
      final nodes = rawNodes
          .whereType<Map>()
          .map((node) => node.map((key, value) => MapEntry('$key', value)))
          .toList(growable: false);
      final updated = DateTime.tryParse('${decoded['updated_at'] ?? ''}');
      return SubscriptionCacheSnapshot(
        accountId: accountId,
        rawConfig: '${decoded['raw_config'] ?? ''}',
        nodes: nodes,
        selectedNodeId: '${decoded['selected_node_id'] ?? ''}',
        updatedAt: updated ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
    } on Object {
      await file.delete().catchError((_) => file);
      return null;
    }
  }

  Future<void> write(SubscriptionCacheSnapshot snapshot) async {
    final accountId = _normalizeAccount(snapshot.accountId);
    if (accountId.isEmpty || snapshot.nodes.isEmpty) return;
    final file = await _cacheFile();
    final temporary = File('${file.path}.tmp');
    final payload = <String, dynamic>{
      'version': 1,
      'account_id': accountId,
      'raw_config': snapshot.rawConfig,
      'nodes': snapshot.nodes,
      'selected_node_id': snapshot.selectedNodeId,
      'updated_at': snapshot.updatedAt.toIso8601String(),
    };
    await temporary.writeAsString(jsonEncode(payload), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<void> clear() async {
    final file = await _cacheFile();
    if (await file.exists()) await file.delete();
    final temporary = File('${file.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
  }

  static String _normalizeAccount(dynamic value) =>
      '${value ?? ''}'.trim().toLowerCase();
}
