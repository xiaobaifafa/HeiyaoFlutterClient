import 'dart:convert';

import 'package:dio/dio.dart';

class BootstrapConfig {
  const BootstrapConfig({
    required this.panelUrls,
    this.announcement = '',
    this.supportUrl = '',
    this.websiteUrl = '',
    this.updates = const <dynamic>[],
  });
  final List<String> panelUrls;
  final String announcement, supportUrl, websiteUrl;
  final List<dynamic> updates;
  factory BootstrapConfig.fromJson(Map<String, dynamic> j) => BootstrapConfig(
    panelUrls:
        (j['panel_api_urls'] ??
                j['panel_urls'] ??
                (j['panel_api_url'] == null ? [] : [j['panel_api_url']]))
            .map<String>((e) => e.toString())
            .toList(),
    announcement: '${j['announcement'] ?? ''}',
    supportUrl: '${j['support_url'] ?? ''}',
    websiteUrl: '${j['website_url'] ?? ''}',
    updates: j['updates'] as List<dynamic>? ?? [],
  );
}

class BootstrapService {
  BootstrapService(this.urls, {Dio? dio})
    : dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 8),
            ),
          );
  final List<String> urls;
  final Dio dio;
  Future<BootstrapConfig?> load() async {
    for (final u in urls) {
      try {
        final r = await dio.get(u);
        dynamic body = r.data;
        if (body is String) body = jsonDecode(body);
        if (body is Map<String, dynamic>) return BootstrapConfig.fromJson(body);
      } catch (_) {}
    }
    return null;
  }
}
